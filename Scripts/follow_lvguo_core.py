#!/usr/bin/env python3
"""
follow_lvguo_core.py — 自动跟进上游 lvguo-core 的 core-v* 发布，
生成檐雀/幕投共用插件包并更新插件目录（plugins.json），让两个 App 无需更新主程序即可自动升级插件。

流程：
  1. gh api 查 Amor5207/lvguo-core 最新 core-v* release（正式版）
  2. 下载该 release 的 core-manifest.json，校验 abiVersion == 1（ABI 变更需人工处理，脚本会退出）
  3. 与 updater/plugins.json 当前 lvguo-core.version 比较，已是最新则退出
  4. 下载 macOS arm64/x86_64 dylib 并按 manifest sha256 校验
  5. 生成 lvguo-core-plugin-<ver>.zip（manifest.json + 两个 dylib，必要时 ad-hoc 签名）
  6. 更新 updater/plugins.json、Scripts/build_plugin.sh 的版本/sha、~/dev/MacPluginKit/LvguoCore.swift
  7. commit + push（eaves-sparrow 与 MacPluginKit）
  8. gh release create plugin-lvguo-core-<ver> 上传 zip
  9. 轮询 Pages 上的 plugins.json 确认新版本已生效

用法:
  python3 Scripts/follow_lvguo_core.py            # 全自动
  python3 Scripts/follow_lvguo_core.py --dry-run  # 只检查/打印，不写入、不推送、不发布
  python3 Scripts/follow_lvguo_core.py --no-push # 本地构建/改文件/commit 但不 push、不建 release
"""
import argparse
import fcntl
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

UPSTREAM_REPO = "Amor5207/lvguo-core"
EAVES_REPO = "zlizpro/eaves-sparrow"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # ~/dev/eaves-sparrow
PLUGIN_JSON = os.path.join(ROOT, "updater", "plugins.json")
BUILD_PLUGIN = os.path.join(ROOT, "Scripts", "build_plugin.sh")
OUT_DIR = os.path.expanduser("~/dev/eavesparrow-release")
CACHE_DIR = os.path.expanduser("~/.cache/eaves-plugins")
MACPLUGINKIT_DIR = os.environ.get("MACPLUGINKIT_DIR", os.path.expanduser("~/dev/MacPluginKit"))
LOCK_PATH = os.path.join(CACHE_DIR, "follow-lvguo.lock")
EXPECTED_ABI = 1

ARCH_ASSETS = [
    ("macos-aarch64", "lvguo-core-macos-aarch64.dylib"),
    ("macos-x86_64", "lvguo-core-macos-x86_64.dylib"),
]


def log(msg):
    print(time.strftime("[%Y-%m-%d %H:%M:%S]"), msg, flush=True)


def run(cmd, cwd=None, check=True, capture=False):
    log("$ " + " ".join(cmd))
    res = subprocess.run(
        cmd, cwd=cwd, check=False,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
        text=True,
    )
    if check and res.returncode != 0:
        if capture:
            sys.stderr.write((res.stdout or "") + (res.stderr or ""))
        raise SystemExit("command failed: %s" % " ".join(cmd))
    return res


def gh_json(args):
    res = run(["gh"] + args, check=True, capture=True)
    return json.loads(res.stdout)


def parse_ver(s):
    parts = []
    for p in str(s).lstrip("v").split("."):
        try:
            parts.append(int(p))
        except ValueError:
            parts.append(0)
    return tuple(parts)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def latest_core_release():
    releases = gh_json(["api", "repos/%s/releases?per_page=50" % UPSTREAM_REPO])
    cands = []
    for r in releases:
        if r.get("draft") or r.get("prerelease"):
            continue
        tag = r.get("tag_name", "")
        m = re.match(r"^core-v(\d+\.\d+\.\d+)$", tag)
        if not m:
            continue
        cands.append((parse_ver(m.group(1)), r))
    if not cands:
        raise SystemExit("no core-v* release found")
    cands.sort(key=lambda x: x[0])
    return cands[-1][1]


def download(url, dest, expected_sha=None, retries=3):
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    if os.path.exists(dest) and expected_sha and sha256_file(dest) == expected_sha:
        return
    last = None
    for i in range(retries):
        tmp = dest + ".part"
        try:
            log("download %s -> %s" % (url, dest))
            subprocess.run(["curl", "-fsSL", "--retry", "2", "-o", tmp, url], check=True)
            if expected_sha:
                got = sha256_file(tmp)
                if got != expected_sha:
                    raise RuntimeError("sha256 mismatch for %s: %s != %s" % (url, got, expected_sha))
            os.replace(tmp, dest)
            return
        except Exception as e:  # noqa
            last = e
            log("download attempt %d failed: %s" % (i + 1, e))
            time.sleep(2)
    raise SystemExit("download failed: %s" % last)


def ensure_signed(path):
    r = subprocess.run(["codesign", "--verify", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if r.returncode != 0:
        run(["codesign", "--force", "-s", "-", path])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--no-push", action="store_true")
    args = ap.parse_args()

    os.makedirs(CACHE_DIR, exist_ok=True)
    lockf = open(LOCK_PATH, "w")
    try:
        fcntl.flock(lockf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        log("another follow-lvguo run is in progress; exiting")
        return 0

    cat = json.load(open(PLUGIN_JSON, encoding="utf-8"))
    cur_entry = cat.get("lvguo-core", {})
    cur_ver = cur_entry.get("version", "0")
    log("current lvguo-core plugin version: %s" % cur_ver)

    rel = latest_core_release()
    tag = rel["tag_name"]
    new_ver = tag[len("core-v"):]
    log("upstream latest: %s" % tag)

    if parse_ver(new_ver) <= parse_ver(cur_ver):
        log("already up to date (%s >= %s)" % (cur_ver, new_ver))
        return 0

    # core-manifest.json 是上游权威集合：版本/ABI/各平台 sha256
    manifest_url = "https://github.com/%s/releases/download/%s/core-manifest.json" % (UPSTREAM_REPO, tag)
    with urllib.request.urlopen(manifest_url, timeout=30) as resp:
        upstream_manifest = json.loads(resp.read().decode("utf-8"))
    if str(upstream_manifest.get("version")) != new_ver:
        raise SystemExit("manifest version %s != tag %s" % (upstream_manifest.get("version"), new_ver))
    abi = int(upstream_manifest.get("abiVersion", 0))
    if abi != EXPECTED_ABI:
        log("ERROR: upstream ABI %s != expected %s — app update needed; refusing auto publish" % (abi, EXPECTED_ABI))
        return 2

    artifacts = upstream_manifest.get("artifacts", {})
    dylib_shas = {}
    dylib_paths = {}
    for arch_key, local_name in ARCH_ASSETS:
        art = artifacts.get(arch_key)
        if not art:
            raise SystemExit("upstream manifest missing artifact %s" % arch_key)
        dest = os.path.join(CACHE_DIR, new_ver, local_name)
        download(art["url"], dest, expected_sha=art["sha256"])
        dylib_shas[arch_key] = art["sha256"]
        dylib_paths[arch_key] = dest

    zip_name = "lvguo-core-plugin-%s.zip" % new_ver
    zip_path = os.path.join(OUT_DIR, zip_name)
    min_app = cur_entry.get("minAppVersion", "0.3.13")

    log("building plugin zip %s" % zip_path)
    os.makedirs(OUT_DIR, exist_ok=True)
    work = tempfile.mkdtemp(prefix="lvguo-plugin-")
    try:
        for arch_key, local_name in ARCH_ASSETS:
            dst = os.path.join(work, local_name)
            shutil.copy2(dylib_paths[arch_key], dst)
            if not args.dry_run:
                ensure_signed(dst)
        manifest = {
            "id": "lvguo-core",
            "name": "GuoDuo core (lvguo-core)",
            "version": new_ver,
            "minAppVersion": min_app,
        }
        with open(os.path.join(work, "manifest.json"), "w", encoding="utf-8") as f:
            json.dump(manifest, f, ensure_ascii=False, indent=2)
            f.write("\n")
        if args.dry_run:
            log("[dry-run] would zip %s -> %s" % (work, zip_path))
            return 0
        if os.path.exists(zip_path):
            os.remove(zip_path)
        run(["zip", "-r", "-q", "-X", zip_path, "."], cwd=work)
    finally:
        shutil.rmtree(work, ignore_errors=True)

    zip_sha = sha256_file(zip_path)
    zip_size = os.path.getsize(zip_path)
    log("zip built: %s (%d bytes, sha256 %s)" % (zip_name, zip_size, zip_sha))

    # 1) plugins.json
    new_entry = {
        "version": new_ver,
        "minAppVersion": min_app,
        "url": "https://github.com/%s/releases/download/plugin-lvguo-core-%s/%s" % (EAVES_REPO, new_ver, zip_name),
        "sha256": zip_sha,
        "size": zip_size,
    }
    cat["lvguo-core"] = new_entry
    with open(PLUGIN_JSON, "w", encoding="utf-8") as f:
        json.dump(cat, f, ensure_ascii=False, indent=2)
        f.write("\n")
    log("updated %s" % PLUGIN_JSON)

    # 2) build_plugin.sh 的版本/sha 手工同步点
    s = open(BUILD_PLUGIN, encoding="utf-8").read()
    s2 = re.sub(r'(local ver="\$\{LVGUO_CORE_VERSION:-)[0-9.]+(\}")', r"\g<1>%s\g<2>" % new_ver, s)
    s2 = re.sub(
        r'# lvguo-core \(GPL-3\.0\) macOS dylibs from the upstream release core-v[0-9.]+',
        '# lvguo-core (GPL-3.0) macOS dylibs from the upstream release core-v%s' % new_ver,
        s2,
    )
    if s2 == s:
        log("WARN: build_plugin.sh LVGUO_CORE_VERSION not updated (pattern not found)")
    s3 = re.sub(
        r'local -a shas=\("[0-9a-f]{64}" "[0-9a-f]{64}"\)',
        'local -a shas=("%s" "%s")' % (dylib_shas["macos-aarch64"], dylib_shas["macos-x86_64"]),
        s2,
    )
    if s3 == s2:
        log("WARN: build_plugin.sh shas not updated (pattern not found)")
    open(BUILD_PLUGIN, "w", encoding="utf-8").write(s3)
    log("updated %s" % BUILD_PLUGIN)

    # 3) MacPluginKit LvguoCoreStore 常量（可选目录）
    core_swift = os.path.join(MACPLUGINKIT_DIR, "Sources", "MacPluginKit", "LvguoCore.swift")
    if os.path.exists(core_swift):
        s = open(core_swift, encoding="utf-8").read()
        s = re.sub(r'static let releaseTag = "core-v[^"]+"', 'static let releaseTag = "core-v%s"' % new_ver, s)
        s = re.sub(r'static let version = "[^"]+"', 'static let version = "%s"' % new_ver, s)
        s = re.sub(
            r'(static var sha256: String \{\n\s*#if arch\(arm64\)\n\s*return ")[0-9a-f]{64}(".*?#else\n\s*return ")[0-9a-f]{64}(")',
            lambda m: m.group(1) + dylib_shas["macos-aarch64"] + m.group(2) + dylib_shas["macos-x86_64"] + m.group(3),
            s,
            flags=re.S,
        )
        open(core_swift, "w", encoding="utf-8").write(s)
        log("updated %s" % core_swift)
    else:
        log("WARN: MacPluginKit not found at %s; skipping constants update" % MACPLUGINKIT_DIR)

    # 4) commit + push
    commit_msg = "plugin: lvguo-core %s (auto-follow upstream %s)" % (new_ver, tag)
    for repo, files in [
        (ROOT, [PLUGIN_JSON, BUILD_PLUGIN]),
        (MACPLUGINKIT_DIR, [core_swift] if os.path.exists(core_swift) else []),
    ]:
        if not files or not os.path.isdir(os.path.join(repo, ".git")):
            continue
        st = run(["git", "-C", repo, "status", "--porcelain", "--"] + files, capture=True).stdout.strip()
        if not st:
            continue
        run(["git", "-C", repo, "add", "--"] + files)
        run(["git", "-C", repo, "commit", "-m", commit_msg])
        if not args.no_push and not args.dry_run:
            run(["git", "-C", repo, "push", "origin", "main"])

    # 5) plugin release
    rel_tag = "plugin-lvguo-core-%s" % new_ver
    if not args.no_push and not args.dry_run:
        check = run(["gh", "release", "view", rel_tag, "-R", EAVES_REPO], check=False, capture=True)
        if check.returncode != 0:
            run(["gh", "release", "create", rel_tag, zip_path, "-R", EAVES_REPO,
                 "--target", "main", "--title", "plugin-lvguo-core %s" % new_ver,
                 "--notes", "Auto-follow upstream %s; plugin manifest version %s (ABI %d)" % (tag, new_ver, abi)])
        else:
            log("release %s already exists" % rel_tag)
        # 6) 等 Pages 上的 catalog 生效（最多 ~90s）
        feed = "https://zlizpro.github.io/eaves-sparrow/plugins.json"
        for i in range(18):
            try:
                with urllib.request.urlopen(feed + "?ts=%d" % int(time.time()), timeout=10) as r:
                    data = json.loads(r.read().decode("utf-8"))
                if data.get("lvguo-core", {}).get("version") == new_ver:
                    log("catalog live: lvguo-core %s" % new_ver)
                    break
            except Exception:
                pass
            time.sleep(5)
        else:
            log("WARN: catalog feed not yet showing %s after 90s (Pages may still be deploying)" % new_ver)

    log("done: lvguo-core %s -> %s" % (cur_ver, new_ver))
    return 0


if __name__ == "__main__":
    sys.exit(main())
