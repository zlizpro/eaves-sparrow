//
//  TransferWebPage.swift
//  eavesparrow
//
//  手机端单文件页面（无外链 CDN，纯局域网离线可用）：
//  选文件（可多选）→ XHR 带进度上传 → Mac 端落盘进搁架；
//  同时列出 Mac 搁架上可下载的文件。
//  token 从 URL query (?t=...) 里读，所有接口自动带上。
//

import Foundation

enum TransferWebPage {
    static let html = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>檐雀 · 传到这台 Mac</title>
<style>
:root{color-scheme:dark}
*{box-sizing:border-box}
body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC","HarmonyOS Sans SC","Noto Sans SC",sans-serif;background:#0e0f13;color:#f2f4f8;padding:20px 16px 48px;-webkit-tap-highlight-color:transparent}
header{display:flex;align-items:center;gap:10px;margin:6px 0 18px}
header .logo{font-size:22px}
header h1{font-size:20px;margin:0}
.muted{color:#8b93a3;font-size:13px}
section{background:#171a21;border:1px solid #262b36;border-radius:14px;padding:14px;margin-bottom:14px}
h2{font-size:15px;margin:0 0 10px;color:#b9c2d0;font-weight:600}
#pick{display:block;text-align:center;font-size:17px;font-weight:600;background:#2f6bff;color:#fff;border-radius:12px;padding:16px;cursor:pointer}
#file{display:none}
.row{padding:10px 0;border-top:1px solid #232833}
.row:first-child{border-top:0}
.row .name{font-size:14px;word-break:break-all}
.bar{height:6px;background:#262b36;border-radius:4px;overflow:hidden;margin-top:6px}
.bar>i{display:block;height:100%;width:0;background:#2f6bff;transition:width .15s}
.stat{font-size:12px;color:#8b93a3;margin-top:4px}
.ok{color:#46d17a}
.err{color:#ff6b6b}
.file{display:flex;align-items:center;justify-content:space-between;gap:10px;padding:10px 0;border-top:1px solid #232833}
.file:first-child{border-top:0}
.file .nm{font-size:14px;word-break:break-all}
.file .meta{font-size:12px;color:#8b93a3;margin-top:2px}
.file a{color:#7fb1ff;text-decoration:none;font-size:14px;white-space:nowrap;padding:6px 2px}
textarea{width:100%;box-sizing:border-box;background:#0e0f13;color:#f2f4f8;border:1px solid #2b3240;border-radius:10px;padding:10px;font:inherit;font-size:14px;resize:vertical;min-height:76px}
textarea:focus{outline:none;border-color:#2f6bff}
.msgrow{display:flex;align-items:center;gap:10px;margin-top:8px}
#sendmsg{background:#2f6bff;color:#fff;border:0;border-radius:10px;padding:10px 16px;font-size:14px;font-weight:600;cursor:pointer}
#sendmsg:disabled{opacity:.5}
</style>
</head>
<body>
<header><span class="logo">🪶</span><div><h1>檐雀</h1><div class="muted">传到这台 Mac</div></div></header>
<section>
  <label id="pick" for="file">选择文件（可多选）</label>
  <input id="file" type="file" multiple>
  <div id="uploads"></div>
</section>
<section>
  <h2>发消息到电脑</h2>
  <textarea id="msg" rows="3" placeholder="输入文字，发送后显示在 Mac 的「檐雀 · 消息」窗口…"></textarea>
  <div class="msgrow"><button id="sendmsg" type="button">发送消息</button><span id="mst" class="stat"></span></div>
</section>
<section>
  <h2>Mac 上的文件</h2>
  <div id="files" class="muted">加载中…</div>
</section>
<script>
const T = new URLSearchParams(location.search).get('t') || '';
function q(s){ return s + (s.indexOf('?') >= 0 ? '&' : '?') + 't=' + encodeURIComponent(T); }
const uploads = document.getElementById('uploads');
const filesEl = document.getElementById('files');
function fmt(n){
  if(n < 1024) return n + ' B';
  if(n < 1048576) return (n / 1024).toFixed(1) + ' KB';
  if(n < 1073741824) return (n / 1048576).toFixed(1) + ' MB';
  return (n / 1073741824).toFixed(2) + ' GB';
}
function uploadOne(file){
  return new Promise(function(resolve){
    const row = document.createElement('div'); row.className = 'row';
    const name = document.createElement('div'); name.className = 'name'; name.textContent = file.name;
    const bar = document.createElement('div'); bar.className = 'bar'; const fill = document.createElement('i');
    const stat = document.createElement('div'); stat.className = 'stat'; stat.textContent = '准备上传…';
    bar.appendChild(fill); row.append(name, bar, stat); uploads.prepend(row);
    const xhr = new XMLHttpRequest();
    xhr.open('POST', q('/api/upload?name=' + encodeURIComponent(file.name)));
    xhr.upload.onprogress = function(e){
      if(e.lengthComputable){
        const p = e.loaded / e.total;
        fill.style.width = (p * 100) + '%';
        stat.textContent = fmt(e.loaded) + ' / ' + fmt(e.total) + ' · ' + Math.round(p * 100) + '%';
      }
    };
    xhr.onload = function(){
      if(xhr.status === 200){
        fill.style.width = '100%';
        stat.className = 'stat ok';
        stat.textContent = '已传到 Mac ✓';
      } else {
        stat.className = 'stat err';
        stat.textContent = '失败（' + xhr.status + '）';
      }
      resolve();
    };
    xhr.onerror = function(){
      stat.className = 'stat err';
      stat.textContent = '网络错误，重试一下';
      resolve();
    };
    xhr.send(file);
  });
}
document.getElementById('file').addEventListener('change', async function(e){
  const fs = Array.from(e.target.files || []);
  e.target.value = '';
  if(!fs.length) return;
  for(const f of fs){ await uploadOne(f); }
  loadFiles();
});
async function loadFiles(){
  try{
    const r = await fetch(q('/api/files'));
    if(!r.ok){ filesEl.textContent = '无法获取文件列表（' + r.status + '）'; return; }
    const d = await r.json();
    const items = d.files || [];
    filesEl.className = '';
    filesEl.innerHTML = '';
    if(!items.length){ filesEl.className = 'muted'; filesEl.textContent = 'Mac 上暂时没有可下载的文件'; return; }
    for(const f of items){
      const row = document.createElement('div'); row.className = 'file';
      const l = document.createElement('div');
      const nm = document.createElement('div'); nm.className = 'nm'; nm.textContent = f.name;
      const meta = document.createElement('div'); meta.className = 'meta'; meta.textContent = fmt(f.size);
      l.append(nm, meta);
      const a = document.createElement('a');
      a.href = q('/api/download/' + encodeURIComponent(f.id));
      a.textContent = '下载';
      a.setAttribute('download', f.name);
      row.append(l, a);
      filesEl.appendChild(row);
    }
  }catch(err){ filesEl.textContent = '无法获取文件列表'; }
}
const mbtn = document.getElementById('sendmsg');
mbtn.addEventListener('click', async function(){
  const ta = document.getElementById('msg');
  const txt = ta.value.trim();
  if(!txt) return;
  const st = document.getElementById('mst');
  st.textContent = '发送中…';
  st.className = 'stat';
  mbtn.disabled = true;
  try{
    const r = await fetch(q('/api/message'), { method:'POST', headers:{'Content-Type':'text/plain; charset=utf-8'}, body: txt });
    if(r.ok){ ta.value = ''; st.className = 'stat ok'; st.textContent = '已发送 ✓'; }
    else { st.className = 'stat err'; st.textContent = '失败 ' + r.status; }
  }catch(err){ st.className = 'stat err'; st.textContent = '网络错误'; }
  finally{ mbtn.disabled = false; setTimeout(function(){ if(st.textContent !== '已发送 ✓') return; st.textContent = ''; }, 2400); }
});
loadFiles();
setInterval(loadFiles, 5000);
</script>
</body>
</html>
"""#
}
