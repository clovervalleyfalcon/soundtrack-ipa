
const $ = (s) => document.querySelector(s);
const audio = $('#audio');
const ICON_PLAY = '<svg viewBox="0 0 24 24" width="16" height="16"><path d="M8 5v14l11-7z" fill="currentColor"/></svg>';
const esc = (s) => (s == null ? '' : String(s)).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

const pending = {};
let seq = 0;
const IS_ANDROID = !!(window.AndroidBridge && window.AndroidBridge.postMessage);
function bridge(action, args) {
  return new Promise((resolve, reject) => {
    const id = ++seq;
    pending[id] = { resolve, reject };
    try {
      if (IS_ANDROID) {
        window.AndroidBridge.postMessage(JSON.stringify({ id, action, args: args || {} }));
      } else {
        window.webkit.messageHandlers.api.postMessage({ id, action, args: args || {} });
      }
    } catch (e) {
      delete pending[id];
      reject(new Error('桥接不可用'));
    }
    setTimeout(() => {
      if (pending[id]) { delete pending[id]; reject(new Error('请求超时')); }
    }, 20000);
  });
}
window.__bridgeReply = function (payload) {
  const p = pending[payload.id];
  if (!p) return;
  delete pending[payload.id];
  if (payload.error) p.reject(new Error(payload.error));
  else p.resolve(payload.data);
};

const state = { mode: 'chart', keyword: '', id: null, name: '', page: 0, total: 0, hasMore: false, loading: false, loaded: 0, source: 'kugou' };
const SRC_NAME = { kugou: '酷狗', kuwo: '酷我', netease: '网易云', migu: '咪咕', qq: 'QQ' };
let currentRow = null;

function setSource(id) {
  state.source = id || 'kugou';
  const b = $('#srcBtn');
  if (b) b.innerHTML = (SRC_NAME[state.source] || '酷狗') + '<i></i>';
}

function setStatus(t) { const el = $('#statusText'); if (el) el.textContent = t || ''; }
function toast(msg) {
  const el = $('#toast');
  el.textContent = msg;
  el.classList.add('show');
  clearTimeout(toast._t);
  toast._t = setTimeout(() => el.classList.remove('show'), 2600);
}

async function loadCharts() {
  try {
    const list = await bridge('charts', {});
    const wrap = $('#chartChips');
    wrap.innerHTML = '';
    list.forEach((c) => {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = 'chip chart-chip';
      b.dataset.id = c.id;
      b.innerHTML = '<span class="dot"></span>' + esc(c.name);
      b.onclick = () => openChart(c, b);
      wrap.appendChild(b);
    });
    setStatus('就绪');
  } catch (e) {
    setStatus('榜单初始化失败');
  }
}

async function openChart(c, btn) {
  document.querySelectorAll('.chart-chip').forEach((x) => x.classList.remove('on'));
  btn.classList.add('on');
  $('#results').innerHTML = '';
  $('#placeholder').hidden = true;
  state.id = c.id; state.name = c.name || '';
  state.mode = 'chart'; state.keyword = '';
  if (state.source !== 'kugou') setSource('kugou');
  state.page = 0; state.total = 0; state.hasMore = false; state.loading = false; state.loaded = 0;
  document.querySelector('.results-wrap').scrollTop = 0;
  setStatus('加载榜单…');
  try {
    await loadPage(1, true);
  } catch (e) {
    setStatus('加载失败');
    toast('榜单加载失败：' + e.message);
    clearTimeout(openChart._t);
    openChart._t = setTimeout(() => {
      if (state.id === c.id) {
        setStatus('正在重试…');
        loadPage(1, true).then(() => setStatus('已恢复')).catch(() => setStatus('仍失败，检查网络'));
      }
    }, 2500);
  }
}

async function loadPage(page, replace) {
  if (state.loading) return;
  if (!replace && !state.hasMore) return;
  state.loading = true;
  if (page > 1) setStatus(state.mode === 'search' ? '正在加载更多搜索结果…' : '正在加载下面 30 首…');
  try {
    const d = state.mode === 'search'
      ? await bridge('search', { keyword: state.keyword, page: page, source: state.source })
      : await bridge('chart', { id: state.id, page: page });
    if (replace) { $('#results').innerHTML = ''; state.loaded = 0; }
    (d.songs || []).forEach((s) => { addRow(s); state.loaded += 1; });
    state.page = d.page || page;
    state.total = d.total || state.loaded;
    state.hasMore = !!d.hasMore;
    const label = state.mode === 'search' ? ('搜索「' + state.keyword + '」') : (state.name || '榜单');
    setStatus(label + ' · 已加载 ' + state.loaded + '/' + state.total + ' 首');
  } finally {
    state.loading = false;
  }
}

async function doSearch(force) {
  const el = $('#searchInput');
  let kw = (el.value || '').trim();
  if (!kw && force) kw = state.keyword || '';
  if (!kw) { el.focus(); return; }
  if (!force && state.mode === 'search' && state.keyword === kw && state.loaded > 0) { el.blur(); return; }
  document.querySelectorAll('.chart-chip').forEach((x) => x.classList.remove('on'));
  $('#results').innerHTML = '';
  const ph = $('#placeholder');
  ph.hidden = true;
  state.mode = 'search';
  state.keyword = kw;
  state.id = null;
  state.name = '';
  state.page = 0; state.total = 0; state.hasMore = false; state.loading = false; state.loaded = 0;
  document.querySelector('.results-wrap').scrollTop = 0;
  setStatus('搜索中…');
  el.blur();
  try {
    await loadPage(1, true);
    if (state.loaded === 0) {
      ph.hidden = false;
      const h = ph.querySelector('h2'), p = ph.querySelector('p');
      if (h) h.textContent = '没有找到相关歌曲';
      if (p) p.textContent = '换个歌名或歌手再试';
      setStatus('搜索「' + kw + '」 · 0 结果');
    }
  } catch (e) {
    setStatus('搜索失败');
    toast('搜索失败：' + e.message);
  }
}

$('#srcBtn').onclick = async () => {
  try {
    const r = await bridge('pickSource', { current: state.source });
    if (!r || !r.source || r.cancel || r.source === state.source) return;
    setSource(r.source);
    if (state.mode === 'search' && state.keyword) {
      doSearch(true);
    } else {
      toast('音源切换到 ' + (SRC_NAME[r.source] || r.source));
    }
  } catch (e) {
    toast('切换音源失败：' + e.message);
  }
};

$('#searchBtn').onclick = doSearch;
$('#searchInput').addEventListener('keydown', (e) => {
  if (e.key === 'Enter' || e.keyCode === 13) {
    e.preventDefault();
    doSearch();
  }
});

function addRow(s) {
  const li = document.createElement('li');
  li.className = 'row';
  li.dataset.title = s.title || '';
  li.dataset.artist = s.artist || '';
  li.dataset.hash = s.hash || '';
  li.dataset.albumId = s.albumId || '';
  li.dataset.source = s.source || 'kugou';
  li.dataset.srcId = s.srcId || s.hash || '';
  li.innerHTML =
    '<div class="r-cover"><span class="ph idx">' + esc(s.index) + '</span><span class="eq"><i></i><i></i><i></i></span></div>' +
    '<div class="r-title"><div class="name">' + esc(s.title) + '</div><div class="artist">' + (esc(s.artist) || '—') + '</div></div>' +
    '<div class="r-album">—</div>' +
    '<div class="r-dur">' + (esc(s.duration) || '—') + '</div>' +
    '<div class="r-source"><span class="tag">' + (SRC_NAME[s.source] || '在线') + '</span></div>' +
    '<div class="r-act"><button class="a-play" title="播放">' + ICON_PLAY + '</button></div>';
  li.querySelector('.a-play').onclick = (e) => { e.stopPropagation(); playRow(li); };
  li.onclick = () => playRow(li);
  $('#results').appendChild(li);
}

document.querySelector('.results-wrap').addEventListener('scroll', () => {
  if (!state.id || !state.hasMore || state.loading) return;
  const el = document.querySelector('.results-wrap');
  if (el.scrollHeight - el.scrollTop - el.clientHeight < 300) {
    loadPage(state.page + 1, false).catch((e) => toast('加载失败：' + e.message));
  }
});

async function playRow(li) {
  if (!li) return;
  currentRow = li;
  document.querySelectorAll('#results .row').forEach((r) => r.classList.remove('playing'));
  li.classList.add('playing');
  if (li.dataset.playUrl) { startPlay(li.dataset.playUrl, li); return; }
  if (li.dataset.busy === '1') return;
  li.dataset.busy = '1';
  li.classList.add('resolving');
  setStatus('解析播放地址…');
  try {
    const r = await bridge('resolve', { source: li.dataset.source, srcId: li.dataset.srcId, title: li.dataset.title, artist: li.dataset.artist, hash: li.dataset.hash, albumId: li.dataset.albumId });
    li.dataset.playUrl = r.playUrl;
    const srcEl = li.querySelector('.r-source');
    if (srcEl) srcEl.innerHTML = '<span class="tag">' + esc(r.source || '在线') + '</span>';
    setStatus('已就绪');
    startPlay(r.playUrl, li);
  } catch (e) {
    setStatus('');
    toast('解析失败：' + e.message);
    li.classList.remove('playing');
  } finally {
    li.dataset.busy = '0';
    li.classList.remove('resolving');
  }
}

function startPlay(url, li) {
  $('#player').dataset.empty = 'false';
  $('#npTitle').textContent = li.dataset.title || '';
  $('#npArtist').textContent = li.dataset.artist || '';
  audio.src = url;
  audio.dataset.retried = '0';
  msMeta(li.dataset.title, li.dataset.artist);
  audio.play().catch(() => toast('点击播放键开始'));
  updatePlayIcon();
  clearTimeout(startPlay._t);
  startPlay._t = setTimeout(preloadNext, 2500);
}

/* 预取下一首，车机方向盘切歌时不用等网络 */
async function preloadNext() {
  const n = neighbor(1);
  if (!n || n.dataset.playUrl || n.dataset.busy === '1') return;
  n.dataset.busy = '1';
  try {
    const r = await bridge('resolve', { source: n.dataset.source, srcId: n.dataset.srcId, title: n.dataset.title, artist: n.dataset.artist, hash: n.dataset.hash, albumId: n.dataset.albumId });
    n.dataset.playUrl = r.playUrl;
    const s = n.querySelector('.r-source');
    if (s) s.innerHTML = '<span class="tag">' + esc(r.source || '在线') + '</span>';
  } catch (e) {
  } finally {
    n.dataset.busy = '0';
  }
}

/* ---- 系统媒体控制：锁屏、蓝牙、CarPlay 车机「正在播放」---- */
const MS = ('mediaSession' in navigator) ? navigator.mediaSession : null;
function msMeta(title, artist) {
  if (!MS || !window.MediaMetadata) return;
  try {
    MS.metadata = new MediaMetadata({
      title: title || '声轨',
      artist: artist || 'Soundtrack',
      album: '声轨 · 在线榜单'
    });
  } catch (e) {}
}
function msState(s) {
  if (!MS) return;
  try { MS.playbackState = s; } catch (e) {}
}
let msPosAt = 0;
function msPos(force) {
  if (!MS || !MS.setPositionState) return;
  if (!isFinite(audio.duration) || audio.duration <= 0) return;
  const now = Date.now();
  if (!force && now - msPosAt < 1000) return;
  msPosAt = now;
  try {
    MS.setPositionState({
      duration: audio.duration,
      playbackRate: audio.playbackRate || 1,
      position: Math.min(audio.currentTime, audio.duration)
    });
  } catch (e) {}
}
function msBind() {
  if (!MS) return;
  const set = (k, fn) => { try { MS.setActionHandler(k, fn); } catch (e) {} };
  set('play', () => { audio.play().catch(() => {}); });
  set('pause', () => audio.pause());
  set('previoustrack', () => prev());
  set('nexttrack', () => next());
  set('stop', () => { audio.pause(); audio.currentTime = 0; });
  set('seekto', (d) => {
    if (d && typeof d.seekTime === 'number') { audio.currentTime = d.seekTime; msPos(true); }
  });
  set('seekbackward', (d) => {
    audio.currentTime = Math.max(0, audio.currentTime - ((d && d.seekOffset) || 10));
    msPos(true);
  });
  set('seekforward', (d) => {
    audio.currentTime = Math.min(audio.duration || 0, audio.currentTime + ((d && d.seekOffset) || 10));
    msPos(true);
  });
}

function updatePlayIcon() {
  const playing = !audio.paused && !!audio.src;
  $('#playBtn').querySelector('.ic-play').hidden = playing;
  $('#playBtn').querySelector('.ic-pause').hidden = !playing;
  msState(playing ? 'playing' : 'paused');
}

function fmt(t) {
  if (!isFinite(t) || t <= 0) return '0:00';
  const m = Math.floor(t / 60), s = Math.floor(t % 60);
  return m + ':' + (s < 10 ? '0' + s : s);
}

$('#playBtn').onclick = () => {
  if (!audio.src) return;
  if (audio.paused) audio.play(); else audio.pause();
};
audio.onplay = () => { updatePlayIcon(); if (IS_ANDROID) bridge('wake', { on: true }).catch(() => {}); };
audio.onpause = () => { updatePlayIcon(); if (IS_ANDROID) bridge('wake', { on: false }).catch(() => {}); };
audio.onended = () => { next(); };
audio.onerror = () => {
  if (audio.src && audio.src.indexOf('https://') === 0 && audio.dataset.retried !== '1') {
    audio.dataset.retried = '1';
    audio.src = audio.src.replace('https://', 'http://');
    audio.play().catch(() => {});
  }
};
audio.ontimeupdate = () => {
  $('#curTime').textContent = fmt(audio.currentTime);
  if (audio.duration) {
    $('#durTime').textContent = fmt(audio.duration);
    $('#seekFill').style.width = (audio.currentTime / audio.duration * 100) + '%';
  }
  msPos(false);
};
$('#seekTrack').onclick = (e) => {
  if (!audio.duration) return;
  const r = e.currentTarget.getBoundingClientRect();
  audio.currentTime = (e.clientX - r.left) / r.width * audio.duration;
};

function neighbor(dir) {
  if (!currentRow) return null;
  return dir > 0 ? currentRow.nextElementSibling : currentRow.previousElementSibling;
}

async function next() {
  let n = neighbor(1);
  if (!n && state.hasMore) {
    await loadPage(state.page + 1, false);
    n = neighbor(1);
  }
  if (n) playRow(n); else setStatus('已经是最后一首');
}

function prev() {
  const p = neighbor(-1);
  if (p) playRow(p); else audio.currentTime = 0;
}

$('#nextBtn').onclick = next;
$('#prevBtn').onclick = prev;

const IS_IOS = /iPhone|iPad|iPod/.test(navigator.userAgent);
const SILENT_WAV = 'data:audio/wav;base64,UklGRiQAAABXQVZFZm10IBAAAAABAAEAgD4AAIA+AAABAAgAZGF0YQAAAAA=';
document.addEventListener('click', function unlock() {
  if (!IS_IOS || audio.dataset.unlocked === '1') return;
  audio.dataset.unlocked = '1';
  const a = new Audio(SILENT_WAV);
  a.play().catch(() => {});
}, true);

msBind();
loadCharts();
