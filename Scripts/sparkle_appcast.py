#!/usr/bin/env python3
"""
sparkle_appcast.py — 给檐雀的 Sparkle appcast 生成/插入一个发布条目。

用法：
  python3 Scripts/sparkle_appcast.py \
      --version 0.31.0 --build 310 \
      --zip ~/Downloads/Yanque-0.31.0.zip \
      --download-url https://github.com/zlizpro/eaves-sparrow/releases/download/v0.31.0/Yanque-0.31.0.zip \
      --notes "本次更新内容…" \
      [--notes-url https://...] [--min-system 14.0] \
      [--appcast updater/appcast.xml] [--bridge-repo zlizpro/yanque] [--no-bridge] [--dry-run]

说明：
- 用 Sparkle 的 sign_update 对 zip 计算 sparkle:edSignature 与 length（私钥默认从登录钥匙串读取；
  可用 --key-file 指定导出的私钥文件，如 ~/.config/yanque/sparkle_private_key）
- 把 <item> 插到 updater/appcast.xml 的 <channel> 最前面（同版本已存在则替换）
- SUPublicEDKey 在 yanque/Info.plist；本脚本不会改它
- 写完 appcast 后默认把 updater/appcast.xml 同步到「跳板仓库」zlizpro/yanque（旧 feed 地址
  https://zlizpro.github.io/yanque/appcast.xml 的来源），让旧版 v0.1.0 也能收到更新；
  --no-bridge 可跳过，--bridge-repo <owner/repo> 可换仓库
"""
import argparse
import datetime
import os
import re
import subprocess
import sys
from email.utils import format_datetime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

CANDIDATE_SIGN_UPDATE = [
    os.path.join(ROOT, '.xcodebuild-dd-release/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update'),
    os.path.join(ROOT, '.xcodebuild-dd/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update'),
]


def find_sign_update():
    env = os.environ.get('SPARKLE_SIGN_UPDATE')
    if env and os.path.exists(env):
        return env
    for p in CANDIDATE_SIGN_UPDATE:
        if os.path.exists(p):
            return p
    # 最后尝试 mdfind（Sparkle 包可能被别处缓存）
    out = subprocess.run(['mdfind', '-name', 'sign_update'], capture_output=True, text=True).stdout.splitlines()
    for p in out:
        if p.endswith('/bin/sign_update') or p.endswith('/sign_update'):
            return p
    sys.exit('找不到 Sparkle 的 sign_update（可用环境变量 SPARKLE_SIGN_UPDATE 指定）')


def sign(zip_path, key_file=None):
    tool = find_sign_update()
    cmd = [tool]
    if key_file:
        cmd += ['--ed-key-file', key_file]
    cmd += [zip_path]
    r = subprocess.run(cmd, capture_output=True, text=True)
    out = (r.stdout or '') + (r.stderr or '')
    if r.returncode != 0:
        sys.exit(f'sign_update 失败:\n{out}')
    m = re.search(r'edSignature="([^"]+)"\s+length="(\d+)"', out)
    if not m:
        m2 = re.search(r'sparkle:edSignature="([^"]+)"\s+length="(\d+)"', out)
        m = m2
    if not m:
        sys.exit(f'无法解析 sign_update 输出:\n{out}')
    return m.group(1), m.group(2)


def xml_escape(s):
    return (s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
             .replace('"', '&quot;'))


def build_item(version, build, download_url, sig, length, notes, notes_url, min_system):
    pub = format_datetime(datetime.datetime.now().astimezone())
    lines = [
        '        <item>',
        f'            <title>Version {xml_escape(version)}</title>',
        f'            <pubDate>{pub}</pubDate>',
        f'            <sparkle:version>{xml_escape(build)}</sparkle:version>',
        f'            <sparkle:shortVersionString>{xml_escape(version)}</sparkle:shortVersionString>',
        f'            <sparkle:minimumSystemVersion>{xml_escape(min_system)}</sparkle:minimumSystemVersion>',
    ]
    if notes_url:
        lines.append(f'            <sparkle:releaseNotesLink>{xml_escape(notes_url)}</sparkle:releaseNotesLink>')
    if notes:
        lines.append('            <description><![CDATA[' + notes.replace(']]>', ']]]]><![CDATA[>') + ']]></description>')
    lines.append(
        f'            <enclosure url="{xml_escape(download_url)}" sparkle:edSignature="{sig}" '
        f'length="{length}" type="application/octet-stream" />')
    lines.append('        </item>')
    return '\n'.join(lines) + '\n'


def insert_item(appcast_path, item_xml, version):
    s = open(appcast_path, encoding='utf-8').read()
    # 同 shortVersionString 的旧 item 删掉（回填/重发）
    pattern = re.compile(
        r'[ \t]*<item>.*?<sparkle:shortVersionString>' + re.escape(version) +
        r'</sparkle:shortVersionString>.*?</item>\n?', re.S)
    s = pattern.sub('', s)
    if '<item>' in s:
        idx = s.index('<item>')
        line_start = s.rfind('\n', 0, idx) + 1
        s = s[:line_start] + item_xml + s[line_start:]
    else:
        marker = '    </channel>'
        if marker not in s:
            sys.exit(f'{appcast_path} 里找不到 </channel>')
        s = s.replace(marker, item_xml + marker, 1)
    open(appcast_path, 'w', encoding='utf-8').write(s)
    return s


def sync_bridge(appcast_path, bridge_repo, version=''):
    """把 appcast 同步到跳板仓库（旧 feed 地址 zlizpro.github.io/<repo>/appcast.xml）。

    跳板仓库只放 .github/workflows/static.yml + updater/appcast.xml 副本。
    失败只告警不中断发版（主 feed 已写好）。
    """
    import shutil
    import tempfile
    content = open(appcast_path, encoding='utf-8').read()
    tmp = tempfile.mkdtemp(prefix='yanque-bridge-')
    try:
        r = subprocess.run(['git', 'clone', '--depth', '1', '-b', 'main',
                            f'https://github.com/{bridge_repo}.git', tmp],
                           capture_output=True, text=True)
        if r.returncode != 0:
            tail = (r.stderr or '').strip().splitlines()
            print(f'⚠️ 跳板仓库 {bridge_repo} 同步跳过（clone 失败）: {tail[-1] if tail else ""}')
            return False
        dest = os.path.join(tmp, 'updater', 'appcast.xml')
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        cur = open(dest, encoding='utf-8').read() if os.path.exists(dest) else ''
        if cur == content:
            print(f'跳板仓库 {bridge_repo} 已是最新，无需同步')
            return True
        open(dest, 'w', encoding='utf-8').write(content)

        def g(*args):
            return subprocess.run(['git', '-C', tmp, *args], capture_output=True, text=True)

        g('add', 'updater/appcast.xml')
        c = g('commit', '-m', ('sync: appcast ' + version + ' from eaves-sparrow').strip())
        if c.returncode != 0:
            print(f'⚠️ 跳板仓库提交失败: {(c.stderr or c.stdout).strip()}')
            return False
        p = g('push', 'origin', 'HEAD:main')
        if p.returncode != 0:
            print(f'⚠️ 跳板仓库推送失败: {(p.stderr or "").strip()}')
            return False
        print(f'跳板仓库 {bridge_repo} 已同步（{len(content)} 字节）')
        return True
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--version', required=True, help='CFBundleShortVersionString, 如 0.31.0')
    ap.add_argument('--build', required=True, help='CFBundleVersion（数字），如 310')
    ap.add_argument('--zip', required=True, help='更新归档（zip）路径')
    ap.add_argument('--download-url', required=True, help='该 zip 的公网下载地址')
    ap.add_argument('--notes', default='', help='更新说明（写入 CDATA）')
    ap.add_argument('--notes-url', default='', help='release notes 外链（可选）')
    ap.add_argument('--min-system', default='14.0')
    ap.add_argument('--appcast', default=os.path.join(ROOT, 'updater', 'appcast.xml'))
    ap.add_argument('--key-file', default=None, help='Sparkle 私钥文件（默认从钥匙串读）')
    ap.add_argument('--dry-run', action='store_true')
    ap.add_argument('--bridge-repo', default='zlizpro/yanque',
                    help='同步 appcast 的跳板仓库 owner/repo（旧 feed 地址）；空字符串禁用')
    ap.add_argument('--no-bridge', action='store_true', help='不向跳板仓库同步')
    a = ap.parse_args()

    zip_path = os.path.expanduser(a.zip)
    if not os.path.exists(zip_path):
        sys.exit(f'找不到 zip: {zip_path}')
    sig, length = sign(zip_path, a.key_file)
    print(f'edSignature={sig[:16]}… length={length}')
    item = build_item(a.version, a.build, a.download_url, sig, length, a.notes, a.notes_url, a.min_system)
    if a.dry_run:
        print(item)
        return
    out = insert_item(a.appcast, item, a.version)
    print(f'已写入 {a.appcast}（{len(out)} 字节）')
    if a.bridge_repo and not a.no_bridge:
        sync_bridge(a.appcast, a.bridge_repo, version=a.version)


if __name__ == '__main__':
    main()
