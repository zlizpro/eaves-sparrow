import Foundation

/// Advanced settings page served on `http://127.0.0.1:<port>/` (Macast's "Advanced Setting"):
/// JSON config editor + log viewer + /api endpoints, same query names Macast uses:
///   GET  /api?query=log            → {"logs": "..."}     (tail of the app log)
///   GET  /api?query=launch-param   → settings JSON object
///   GET  /api?query=plugin-info    → {"platform","version","plugins":[...]}  (built-in players/protocols)
///   POST /   save-launch-param=<json> → {"code":0,"message":"success"} | {"code":1,...}
enum WebAdmin {
    static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.8.1"
    }

    // MARK: - helpers

    static func jsonResponse(_ obj: [String: Any], status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json;charset=utf-8"], body: data)
    }

    static func queryValue(_ query: String, _ key: String) -> String {
        for part in query.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count >= 1 else { continue }
            if kv[0] == key {
                let raw = kv.count > 1 ? kv[1] : ""
                return raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
            }
        }
        return ""
    }

    static func tailLog(maxBytes: Int = 65536) -> String {
        let path = Log.shared.logPath
        guard let fh = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? fh.seek(toOffset: start)
        let data = (try? fh.readToEnd()) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func settingsJSONString() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(SettingsStore.shared.settings) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    // MARK: - /api

    static func api(query: String) -> HTTPResponse {
        switch queryValue(query, "query") {
        case "log":
            return jsonResponse(["logs": tailLog()])

        case "launch-param", "settings":
            let s = settingsJSONString()
            if let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] {
                return jsonResponse(obj)
            }
            return jsonResponse([:])

        case "plugin-info":
            return jsonResponse([
                "platform": "darwin",
                "version": version,
                "plugins": pluginInfo(),
            ])

        default:
            return jsonResponse([
                "api?query=log": "get logs of 幕投",
                "api?query=launch-param": "get settings of 幕投",
                "api?query=plugin-info": "built-in players / protocols",
            ])
        }
    }

    /// Built-in "plugins" (Macast listed its renderer/protocol plugins here; we have no plugin
    /// loader, so this reports the native capabilities instead).
    static func pluginInfo() -> [[String: Any]] {
        [
            ["type": "renderer", "title": "内嵌 MPV (libmpv)", "desc": "内嵌 libmpv + 自绘 HUD 播放窗", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "renderer", "title": "外部 mpv", "desc": "系统 mpv 子进程 + IPC", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "renderer", "title": "IINA", "desc": "iina-cli + mpv IPC", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "renderer", "title": "浏览器", "desc": "系统默认浏览器打开（可选复制链接）", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "renderer", "title": "直播列表", "desc": "M3U8 直播频道列表", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "protocol", "title": "DLNA", "desc": "UPnP/DLNA MediaRenderer (AVTransport/RenderingControl/ConnectionManager)", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "protocol", "title": "NVA 哔哩必连", "desc": "云视听小电视 NirvanaControl 协议 + 弹幕", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "protocol", "title": "Google Cast", "desc": "外挂 cast-receiver (v2)", "author": "幕投", "version": version, "platform": "darwin"],
            ["type": "protocol", "title": "AirPlay", "desc": "外挂 UxPlay（iPhone/iPad/Mac 屏幕镜像 + 音频，GPLv3）", "author": "幕投", "version": version, "platform": "darwin"],
        ]
    }

    // MARK: - page

    static func page() -> HTTPResponse {
        HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: html)
    }

    private static let html = #"""
    <!doctype html>
    <html lang="zh-CN"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>幕投 · 高级设置</title>
    <style>
      body{font:14px/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;max-width:860px;margin:24px auto;padding:0 16px;color:#222}
      h1{font-size:22px;margin:0 0 4px} h2{font-size:16px;margin:26px 0 8px}
      .sub{color:#777;font-size:12px} .row{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
      textarea{width:100%;box-sizing:border-box;font:12px/1.45 ui-monospace,Menlo,monospace;border:1px solid #ccc;border-radius:6px;padding:10px;background:#fafafa}
      #cfg{height:300px} #log{height:220px;white-space:pre;overflow:auto}
      button{font:13px -apple-system,sans-serif;padding:6px 14px;border-radius:6px;border:1px solid #bbb;background:#fff;cursor:pointer}
      button.primary{background:#0a7cff;border-color:#0a7cff;color:#fff}
      button:hover{opacity:.85} .msg{color:#0a7cff;font-size:12px} .err{color:#d33}
      code{background:#f1f1f1;padding:1px 4px;border-radius:3px}
      .faq li{margin:6px 0} .tags span{display:inline-block;background:#eef4ff;border-radius:4px;padding:1px 6px;margin:2px 4px 2px 0;font-size:12px}
      hr{border:0;border-top:1px solid #eee;margin:22px 0}
      @media (prefers-color-scheme: dark){
        body{color:#e6e6e6;background:#111}
        .sub{color:#9a9a9a}
        textarea{border-color:#3a3a3a;background:#1b1b1b;color:#e6e6e6}
        button{border-color:#444;background:#222;color:#e6e6e6}
        button.primary{background:#0a7cff;border-color:#0a7cff;color:#fff}
        .msg{color:#4da3ff} .err{color:#ff6b6b}
        code{background:#2a2a2a}
        .tags span{background:#1e2a44}
        hr{border-top-color:#2a2a2a}
      }
    </style></head><body>
    <h1>幕投 <span class="sub">高级设置 · v<span id="ver">–</span></span></h1>
    <div class="sub">DLNA / NVA（哔哩必连）/ Google Cast 投屏接收 · <span id="host"></span></div>
    <hr>
    <h2>配置（JSON，等同 settings.json）</h2>
    <div class="row"><button class="primary" onclick="saveCfg()">保存并重启服务</button>
      <button onclick="loadCfg()">重新载入</button><span id="msg" class="msg"></span></div>
    <textarea id="cfg" spellcheck="false"></textarea>
    <div class="sub">常用键：<code>friendlyName</code> 设备名 · <code>port</code> HTTP 端口（0=自动）· <code>player</code> embedded/mpv/iina/browser/live ·
      <code>playerWindowSize</code> small/standard/large/auto/fullscreen · <code>playerWindowPosition</code> center/topRight/topLeft/bottomRight/bottomLeft ·
      <code>ontop</code> · <code>hwdecEnabled</code> · <code>forceDedicatedGPU</code> · <code>defaultVolume</code> · <code>language</code> system/zh/en ·
      <code>nvaEnabled</code> · <code>castEnabled</code> · <code>blockedInterfaces</code> / <code>additionalInterfaces</code>（网卡名数组）· <code>autoCheckUpdate</code> · <code>startAtLogin</code></div>
    <h2>内置播放器 / 协议</h2>
    <div id="plugins" class="tags"></div>
    <h2>日志（最近 64 KB）</h2>
    <div class="row"><button onclick="loadLog()">刷新日志</button><span class="sub" id="logpath"></span></div>
    <textarea id="log" readonly spellcheck="false"></textarea>
    <hr>
    <h2>FAQ</h2>
    <ul class="faq">
      <li><b>怎么用？</b> 打开 幕投，菜单栏出现图标；手机/电视上的投屏按钮选择本机设备即可（DLNA、云视听小电视、Google Cast）。</li>
      <li><b>找不到设备？</b> 确认手机与电脑在同一 Wi-Fi；路由器关闭 AP 隔离；检查 macOS 防火墙是否拦截；有线+无线混用时可在 <code>blockedInterfaces</code> 里屏蔽多余网卡（如 <code>["en1"]</code>，<code>ifconfig</code> 可查网卡名）。</li>
      <li><b>改完配置没生效？</b> 这个页面保存后会自动重启服务；修改 <code>port</code> 若端口被占用会自动换一个空闲端口并写回。</li>
      <li><b>配置文件在哪？</b> <code>~/Library/Application Support/Yanque/Cast/settings.json</code>；直播列表 <code>live.m3u8</code> 同目录；日志 <code>~/Library/Logs/MacastNext.log</code>。</li>
      <li><b>网卡过滤：</b> <code>blockedInterfaces</code> 排除（如 VPN 的 utun、桥接接口），<code>additionalInterfaces</code> 额外加入。</li>
    </ul>
    <script>
    const $ = id => document.getElementById(id);
    $('host').textContent = location.host;
    async function loadCfg(){ try{ const r = await fetch('/api?query=launch-param'); $('cfg').value = JSON.stringify(await r.json(), null, 4); }catch(e){ $('msg').textContent='加载失败：'+e; } }
    async function saveCfg(){
      const v = $('cfg').value;
      try { JSON.parse(v); } catch(e) { $('msg').className='msg err'; $('msg').textContent='json format error'; return; }
      try {
        const r = await fetch('/', {method:'POST', headers:{'Content-Type':'application/x-www-form-urlencoded'}, body:'save-launch-param='+encodeURIComponent(v)});
        const j = await r.json();
        if (j.code === 0) { $('msg').className='msg'; $('msg').textContent='已保存，服务正在重启…'; }
        else { $('msg').className='msg err'; $('msg').textContent='保存失败：'+j.message; }
      } catch(e) { $('msg').className='msg err'; $('msg').textContent='保存失败：'+e; }
    }
    async function loadLog(){
      try { const r = await fetch('/api?query=log'); const j = await r.json();
        const el = $('log'); el.textContent = j.logs || ''; el.scrollTop = el.scrollHeight;
      } catch(e) {}
    }
    async function loadInfo(){
      $('logpath').textContent = '~/Library/Logs/MacastNext.log';
      try { const r = await fetch('/api?query=plugin-info'); const j = await r.json();
        $('ver').textContent = j.version || '';
        $('plugins').innerHTML = (j.plugins||[]).map(p => '<span title="'+p.desc+'">'+(p.type==='protocol'?'协议 · ':'播放器 · ')+p.title+'</span>').join('');
      } catch(e) {}
    }
    loadCfg(); loadInfo(); loadLog();
    </script>
    </body></html>
    """#
    // MARK: - 文件传送网页（手机浏览器上传，配合 LocalSend）

    /// GET /files — mobile-friendly upload page (browser → ~/Downloads/幕投/).
    static func filesPage() -> HTTPResponse {
        let html = """
<!doctype html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>幕投 · 文件传送</title>
<style>
  body { font-family: -apple-system, "PingFang SC", "Microsoft YaHei", sans-serif; max-width: 680px; margin: 0 auto; padding: 22px 16px; color: #1d1d1f; background: #f5f6f8; }
  h1 { font-size: 20px; margin: 0 0 4px; }
  .sub { color: #667788; font-size: 12px; margin-bottom: 14px; line-height: 1.5; }
  .card { background: #fff; border-radius: 14px; padding: 16px; box-shadow: 0 1px 4px rgba(0,0,0,.08); margin-bottom: 14px; }
  #pick { display: block; width: 100%; padding: 16px; border: 2px dashed #9aa7b8; border-radius: 12px; background: #fbfcfe; font-size: 15px; box-sizing: border-box; }
  .row { display: flex; align-items: center; gap: 8px; margin-top: 10px; font-size: 13px; }
  .nm { flex: 0 1 42%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .bar { flex: 1; height: 6px; background: #e6eaf0; border-radius: 3px; overflow: hidden; }
  .bar i { display: block; height: 100%; width: 0; background: #2f7ef7; }
  .st { min-width: 54px; text-align: right; }
  .ok { color: #1a7f37; } .err { color: #c62828; }
  a { color: #2f7ef7; font-size: 12px; text-decoration: none; }
  .t { font-size: 14px; font-weight: 600; margin-bottom: 8px; }
  textarea { display: block; width: 100%; box-sizing: border-box; padding: 10px; border: 1px solid #c9d1dc; border-radius: 10px; font: inherit; font-size: 14px; resize: vertical; }
  #sendmsg { margin-top: 8px; padding: 8px 14px; border: 0; border-radius: 8px; background: #2f7ef7; color: #fff; font-size: 14px; }
  #sendmsg:disabled { opacity: .5; }
  #mst { margin-left: 8px; font-size: 12px; }
</style>
</head>
<body>
  <h1>幕投 · 文件传送</h1>
  <div class="sub">同一 Wi-Fi 下手机浏览器直接上传，无需安装 App · 保存到电脑「下载/幕投」文件夹</div>
  <div class="card">
    <input id="pick" type="file" multiple>
    <div id="list"></div>
  </div>
  <div class="card">
    <div class="t">发消息到电脑</div>
    <textarea id="msg" rows="3" placeholder="输入文字，发送后显示在电脑的「幕投 · 消息」窗口…"></textarea>
    <button id="sendmsg" type="button">发送消息</button><span id="mst"></span>
  </div>
  <div class="sub"><a href="/">打开幕投高级设置</a></div>
<script>
  var dv = document.getElementById('list');
  document.getElementById('pick').addEventListener('change', async function (e) {
    var files = Array.prototype.slice.call(e.target.files || []);
    for (var i = 0; i < files.length; i++) {
      var f = files[i];
      var row = document.createElement('div');
      row.className = 'row';
      var nm = document.createElement('span'); nm.className = 'nm'; nm.textContent = f.name;
      var barW = document.createElement('div'); barW.className = 'bar'; var bar = document.createElement('i'); barW.appendChild(bar);
      var st = document.createElement('span'); st.className = 'st'; st.textContent = '…';
      row.appendChild(nm); row.appendChild(barW); row.appendChild(st); dv.appendChild(row);
      await new Promise(function (res) {
        var x = new XMLHttpRequest();
        x.open('POST', '/api/files/upload?name=' + encodeURIComponent(f.name));
        x.upload.onprogress = function (ev) { if (ev.lengthComputable) bar.style.width = Math.round(ev.loaded / ev.total * 100) + '%'; };
        x.onload = function () {
          if (x.status === 200) { bar.style.width = '100%'; st.textContent = '完成 ✓'; st.className = 'st ok'; }
          else { st.textContent = '失败 ' + x.status; st.className = 'st err'; }
          res();
        };
        x.onerror = function () { st.textContent = '网络错误'; st.className = 'st err'; res(); };
        x.send(f);
      });
    }
    e.target.value = '';
  });
  var mbtn = document.getElementById('sendmsg');
  mbtn.addEventListener('click', async function () {
    var ta = document.getElementById('msg');
    var txt = ta.value.trim();
    if (!txt) return;
    var st = document.getElementById('mst');
    st.style.color = '#667788'; st.textContent = '发送中…';
    try {
      var r = await fetch('/api/message', { method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body: txt });
      if (r.ok) { ta.value = ''; st.style.color = '#1a7f37'; st.textContent = '已发送 ✓'; }
      else { st.style.color = '#c62828'; st.textContent = '失败 ' + r.status; }
    } catch (err) {
      st.style.color = '#c62828'; st.textContent = '网络错误';
    }
    setTimeout(function () { st.textContent = ''; }, 2400);
  });
</script>
</body>
</html>
"""
        return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: html)
    }

}
