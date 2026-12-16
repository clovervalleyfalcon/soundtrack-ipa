
const $ = (s) => document.querySelector(s);
const audio = $('#audio');
const ICON_PLAY = '<svg viewBox="0 0 24 24" width="16" height="16"><path d="M8 5v14l11-7z" fill="currentColor"/></svg>';
const ICON_PAUSE = '<svg viewBox="0 0 24 24" width="16" height="16"><path d="M7 5h4v14H7zM13 5h4v14h-4z" fill="currentColor"/></svg>';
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

const state = { mode: 'chart', keyword: '', id: null, name: '', page: 0, total: 0, hasMore: false, loading: false, loaded: 0, source: 'kugou', playlists: [], playlistId: null };
const SRC_NAME = { kugou: '酷狗', kuwo: '酷我', netease: '网易云', migu: '咪咕', qq: 'QQ' };
let currentRow = null;

const ICON_HEART = '<svg viewBox="0 0 24 24" width="16" height="16"><path d="M12 20.1l-1.05-.95C6.1 14.7 3 11.9 3 8.6 3 5.9 5.2 3.8 7.9 3.8c1.6 0 3.1.75 4.1 1.95C13 4.55 14.5 3.8 16.1 3.8 18.8 3.8 21 5.9 21 8.6c0 3.3-3.1 6.1-7.95 10.55L12 20.1z" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"/></svg>';
const ICON_HEART_ON = '<svg viewBox="0 0 24 24" width="16" height="16"><path d="M12 20.1l-1.05-.95C6.1 14.7 3 11.9 3 8.6 3 5.9 5.2 3.8 7.9 3.8c1.6 0 3.1.75 4.1 1.95C13 4.55 14.5 3.8 16.1 3.8 18.8 3.8 21 5.9 21 8.6c0 3.3-3.1 6.1-7.95 10.55L12 20.1z" fill="currentColor"/></svg>';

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
  $('#myListChip').classList.remove('on');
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
  $('#myListChip').classList.remove('on');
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
  li.dataset.duration = s.duration || '';
  li.innerHTML =
    '<div class="r-cover"><span class="ph idx">' + esc(s.index) + '</span><span class="eq"><i></i><i></i><i></i></span></div>' +
    '<div class="r-title"><div class="name">' + esc(s.title) + '</div><div class="artist">' + (esc(s.artist) || '—') + '</div></div>' +
    '<div class="r-album">—</div>' +
    '<div class="r-dur">' + (esc(s.duration) || '—') + '</div>' +
    '<div class="r-source"><span class="tag">' + (SRC_NAME[s.source] || '在线') + '</span></div>' +
    '<div class="r-act">' +
    '<button class="a-fav" title="收藏到歌单">' + ICON_HEART + '</button>' +
    '<button class="a-play" title="播放">' + ICON_PLAY + '</button>' +
    '</div>';
  const favBtn = li.querySelector('.a-fav');
  updateFavIcon(favBtn, favedCount(s) > 0);
  favBtn.onclick = (e) => { e.stopPropagation(); openFavSheet(s, li); };
  li.querySelector('.a-play').onclick = (e) => { e.stopPropagation(); toggleRow(li); };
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
  audio.play().then(updatePlayIcon).catch(() => toast('点击播放键开始'));
  updatePlayIcon();
  loadLyric(li);
  clearTimeout(startPlay._t);
  startPlay._t = setTimeout(preloadNext, 2500);
}

function toggleRow(li) {
  if (!li) return;
  const sameSong = (li === currentRow) && !!audio.src;
  if (sameSong && !audio.paused) { audio.pause(); return; }
  if (sameSong && audio.paused) {
    audio.play().then(updatePlayIcon).catch(() => {});
    setTimeout(updatePlayIcon, 60);
    return;
  }
  playRow(li);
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
  const btn = $('#playBtn');
  if (btn) {
    btn.classList.toggle('is-playing', playing);
    btn.setAttribute('aria-label', playing ? '暂停' : '播放');
    const ip = btn.querySelector('.ic-play');
    const iz = btn.querySelector('.ic-pause');
    if (ip) ip.hidden = playing;
    if (iz) iz.hidden = !playing;
  }
  $('#results').querySelectorAll('.row').forEach((r) => {
    const on = playing && r === currentRow;
    r.classList.toggle('is-on', on);
    const ib = r.querySelector('.a-play');
    if (ib) {
      ib.innerHTML = on ? ICON_PAUSE : ICON_PLAY;
      ib.title = on ? '暂停' : '播放';
    }
  });
  const nb = $('#nowPlay');
  if (nb) {
    nb.classList.toggle('is-playing', playing);
    nb.innerHTML = playing
      ? '<svg viewBox="0 0 24 24" width="26" height="26"><path d="M8 5h3.4v14H8zM12.6 5H16v14h-3.4z" fill="currentColor"/></svg>'
      : '<svg viewBox="0 0 24 24" width="26" height="26"><path d="M9 5.5v13l10-6.5z" fill="currentColor"/></svg>';
  }
  msState(playing ? 'playing' : 'paused');
  syncLyric(false);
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
audio.onplaying = () => updatePlayIcon();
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
  nowTick();
  syncLyric(false);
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

/* ================= 个人歌单 ================= */
const PL_KEY = 'soundtrack.playlists';

function songKey(s) {
  return (s.source || 'kugou') + '|' + (s.srcId || s.hash || '') + '|' + (s.title || '') + '|' + (s.artist || '');
}
function pickSongFields(s) {
  return {
    title: s.title || '', artist: s.artist || '', duration: s.duration || '--:--',
    hash: s.hash || '', albumId: s.albumId || '',
    srcId: s.srcId || s.hash || '', source: s.source || 'kugou'
  };
}
function favedLists(s) {
  const k = songKey(s);
  return state.playlists.filter((p) => (p.songs || []).some((x) => songKey(x) === k));
}
function favedCount(s) { return favedLists(s).length; }
function updateFavIcon(btn, on) {
  if (!btn) return;
  btn.classList.toggle('on', !!on);
  btn.innerHTML = on ? ICON_HEART_ON : ICON_HEART;
}
function newPlaylistId() {
  return 'pl' + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
}
function updateMyListChip() {
  const c = $('#myListCount');
  if (c) c.textContent = state.playlists.length ? String(state.playlists.length) : '';
}

let plSaveTimer = null;
function savePlaylists() {
  clearTimeout(plSaveTimer);
  plSaveTimer = setTimeout(() => {
    bridge('kvSet', { key: PL_KEY, value: JSON.stringify(state.playlists) }).catch(() => {
      toast('歌单保存失败，请重试');
    });
  }, 200);
}

async function loadPlaylists() {
  try {
    const r = await bridge('kvGet', { key: PL_KEY });
    const raw = (r && r.value) ? r.value : '';
    const arr = raw ? JSON.parse(raw) : [];
    state.playlists = Array.isArray(arr) ? arr.filter((p) => p && p.id && p.name) : [];
    state.playlists.forEach((p) => { if (!Array.isArray(p.songs)) p.songs = []; });
  } catch (e) {
    state.playlists = [];
  }
  updateMyListChip();
}

/* ---------- 通用底部弹层 ---------- */
function showSheet(cfg) {
  const sheet = $('#sheet');
  const body = $('#sheetBody');
  const acts = $('#sheetActions');
  $('#sheetTitle').textContent = cfg.title || '';
  body.innerHTML = '';
  acts.innerHTML = '';

  if (cfg.text) {
    const p = document.createElement('div');
    p.className = 'sheet-text';
    p.textContent = cfg.text;
    body.appendChild(p);
  }
  let inputEl = null;
  if (cfg.input) {
    inputEl = document.createElement('input');
    inputEl.className = 'sheet-input';
    inputEl.type = 'text';
    inputEl.setAttribute('autocomplete', 'off');
    inputEl.setAttribute('autocorrect', 'off');
    inputEl.setAttribute('autocapitalize', 'off');
    inputEl.maxLength = 40;
    inputEl.placeholder = cfg.input.placeholder || '';
    inputEl.value = cfg.input.value || '';
    body.appendChild(inputEl);
  }
  (cfg.items || []).forEach((it) => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'sheet-item';
    b.innerHTML = '<span class="nm">' + esc(it.label) + '</span>' +
      (it.count != null ? '<span class="ct">' + it.count + ' 首</span>' : '') +
      (it.checked ? '<span class="ck">✓</span>' : '');
    b.onclick = it.onClick;
    body.appendChild(b);
  });
  const list = cfg.actions || [];
  acts.style.display = list.length ? 'flex' : 'none';
  list.forEach((a) => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'sheet-btn' + (a.primary ? ' primary' : '') + (a.danger ? ' danger' : '');
    b.textContent = a.label;
    b.onclick = () => { if (a.onClick) a.onClick(inputEl ? inputEl.value : null, inputEl); };
    acts.appendChild(b);
  });

  sheet.hidden = false;
  requestAnimationFrame(() => sheet.classList.add('show'));
  if (inputEl) setTimeout(() => { try { inputEl.focus(); } catch (e) {} }, 150);
}
function hideSheet() {
  const sheet = $('#sheet');
  if (!sheet || sheet.hidden) return;
  sheet.classList.remove('show');
  setTimeout(() => { sheet.hidden = true; }, 190);
}

/* ---------- 收藏 ---------- */
function openFavSheet(song, li) {
  if (!state.playlists.length) { promptNewPlaylist(song, li); return; }
  const k = songKey(song);
  showSheet({
    title: '收藏到歌单',
    text: '「' + (song.title || '') + '」',
    items: state.playlists.map((p) => ({
      label: p.name,
      count: p.songs.length,
      checked: p.songs.some((x) => songKey(x) === k),
      onClick: () => toggleInPlaylist(p.id, song, li)
    })),
    actions: [
      { label: '＋ 新建歌单', onClick: () => promptNewPlaylist(song, li) },
      { label: '关闭', onClick: hideSheet }
    ]
  });
}

function toggleInPlaylist(pid, song, li) {
  const pl = state.playlists.find((p) => p.id === pid);
  if (!pl) return;
  const k = songKey(song);
  const idx = pl.songs.findIndex((x) => songKey(x) === k);
  let added;
  if (idx >= 0) { pl.songs.splice(idx, 1); added = false; }
  else { pl.songs.push(pickSongFields(song)); added = true; }
  savePlaylists();
  updateMyListChip();
  if (li) updateFavIcon(li.querySelector('.a-fav'), favedCount(song) > 0);
  toast(added ? ('已收藏到「' + pl.name + '」') : ('已从「' + pl.name + '」移出'));
  hideSheet();
  if (state.mode === 'playlist' && state.playlistId === pid) {
    setTimeout(() => openPlaylist(pid), 200);
  }
}

function promptNewPlaylist(song, li) {
  showSheet({
    title: '新建歌单',
    text: song ? ('把「' + (song.title || '') + '」放进去') : '',
    input: { placeholder: '给歌单起个名字，比如 通勤路上', value: '' },
    actions: [
      { label: '取消', onClick: hideSheet },
      {
        label: '创建', primary: true,
        onClick: (val, inputEl) => {
          const name = (val || '').trim();
          if (!name) { if (inputEl) inputEl.focus(); return; }
          const pl = { id: newPlaylistId(), name: name, songs: [] };
          if (song) pl.songs.push(pickSongFields(song));
          state.playlists.push(pl);
          savePlaylists();
          updateMyListChip();
          if (li) updateFavIcon(li.querySelector('.a-fav'), true);
          hideSheet();
          toast('已创建「' + name + '」' + (song ? '，并收藏了这首歌' : ''));
          if (state.mode === 'playlists') renderPlaylists();
          else if (state.mode === 'playlist' && state.playlistId) setTimeout(() => openPlaylist(state.playlistId), 200);
        }
      }
    ]
  });
}

/* ---------- 歌单列表 / 详情 ---------- */
function renderPlaylists() {
  state.mode = 'playlists';
  state.playlistId = null;
  state.id = null; state.name = ''; state.keyword = '';
  state.page = 0; state.total = 0; state.hasMore = false; state.loading = false; state.loaded = 0;
  $('#results').innerHTML = '';
  $('#placeholder').hidden = true;
  document.querySelectorAll('.chart-chip').forEach((x) => x.classList.remove('on'));
  $('#myListChip').classList.add('on');
  document.querySelector('.results-wrap').scrollTop = 0;
  setStatus('我的歌单 · ' + state.playlists.length + ' 个');

  const ul = $('#results');

  const add = document.createElement('li');
  add.className = 'row pl-row pl-add';
  add.innerHTML =
    '<div class="r-cover"><span class="ph idx">+</span></div>' +
    '<div class="r-title"><div class="name">新建歌单</div><div class="artist">建一个自己的歌单</div></div>' +
    '<div class="r-album">—</div><div class="r-dur">—</div><div class="r-source"></div>' +
    '<div class="r-act"></div>';
  add.onclick = () => promptNewPlaylist(null, null);
  ul.appendChild(add);

  if (!state.playlists.length) {
    setStatus('还没有歌单 · 点上面那行新建一个');
    return;
  }

  state.playlists.forEach((pl) => {
    const li = document.createElement('li');
    li.className = 'row pl-row';
    li.innerHTML =
      '<div class="r-cover"><span class="ph idx">♪</span></div>' +
      '<div class="r-title"><div class="name">' + esc(pl.name) + '</div>' +
      '<div class="artist">' + pl.songs.length + ' 首</div></div>' +
      '<div class="r-album">—</div><div class="r-dur">—</div><div class="r-source"></div>' +
      '<div class="r-act">' +
      '<button class="a-rename" title="改名">✎</button>' +
      '<button class="a-del" title="删除">✕</button>' +
      '</div>';
    li.onclick = () => openPlaylist(pl.id);
    li.querySelector('.a-rename').onclick = (e) => { e.stopPropagation(); renamePlaylist(pl.id); };
    li.querySelector('.a-del').onclick = (e) => { e.stopPropagation(); deletePlaylist(pl.id); };
    ul.appendChild(li);
  });
}

function openPlaylist(pid) {
  const pl = state.playlists.find((p) => p.id === pid);
  if (!pl) { renderPlaylists(); return; }
  state.mode = 'playlist';
  state.playlistId = pid;
  state.id = null; state.name = pl.name; state.keyword = '';
  state.page = 0; state.total = pl.songs.length; state.hasMore = false;
  state.loading = false; state.loaded = 0;
  $('#results').innerHTML = '';
  $('#placeholder').hidden = true;
  document.querySelectorAll('.chart-chip').forEach((x) => x.classList.remove('on'));
  $('#myListChip').classList.add('on');
  document.querySelector('.results-wrap').scrollTop = 0;

  if (!pl.songs.length) {
    setStatus('「' + pl.name + '」还是空的');
    const ph = $('#placeholder');
    ph.hidden = false;
    const h = ph.querySelector('h2'), p = ph.querySelector('p');
    if (h) h.textContent = '这个歌单还没有歌';
    if (p) p.textContent = '在榜单或搜索结果里，点每首歌右边的心形就能收藏';
    return;
  }

  pl.songs.forEach((s, i) => { addRow(Object.assign({}, s, { index: i + 1 })); state.loaded += 1; });
  setStatus('「' + pl.name + '」 · ' + pl.songs.length + ' 首');
}

function renamePlaylist(pid) {
  const pl = state.playlists.find((p) => p.id === pid);
  if (!pl) return;
  showSheet({
    title: '重命名歌单',
    input: { placeholder: '新的名字', value: pl.name },
    actions: [
      { label: '取消', onClick: hideSheet },
      {
        label: '保存', primary: true,
        onClick: (val, inputEl) => {
          const name = (val || '').trim();
          if (!name) { if (inputEl) inputEl.focus(); return; }
          pl.name = name;
          savePlaylists();
          hideSheet();
          if (state.mode === 'playlists') renderPlaylists();
          else if (state.mode === 'playlist' && state.playlistId === pid) {
            setStatus('「' + name + '」 · ' + pl.songs.length + ' 首');
          }
          toast('改好了：' + name);
        }
      }
    ]
  });
}

function deletePlaylist(pid) {
  const pl = state.playlists.find((p) => p.id === pid);
  if (!pl) return;
  showSheet({
    title: '删除歌单',
    text: '「' + pl.name + '」里的 ' + pl.songs.length + ' 首歌会一起删掉，删了找不回来。',
    actions: [
      { label: '取消', onClick: hideSheet },
      {
        label: '删除', danger: true,
        onClick: () => {
          state.playlists = state.playlists.filter((p) => p.id !== pid);
          savePlaylists();
          updateMyListChip();
          hideSheet();
          renderPlaylists();
          toast('已删除「' + pl.name + '」');
        }
      }
    ]
  });
}

$('#myListChip').onclick = () => renderPlaylists();
$('#sheetMask').onclick = hideSheet;

/* ================= 歌词页 ================= */
let lyricLines = [];
let lyricIndex = -1;
let lyricKey = '';
const LY_RE = /\[(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g;

function parseLrc(txt) {
  const out = [];
  if (!txt) return out;
  txt.split(/\r?\n/).forEach((line) => {
    LY_RE.lastIndex = 0;
    const times = [];
    let m;
    while ((m = LY_RE.exec(line)) !== null) {
      const mm = parseInt(m[1], 10);
      const ss = parseInt(m[2], 10);
      const frac = m[3] ? parseInt((m[3] + '000').slice(0, 3), 10) / 1000 : 0;
      times.push(mm * 60 + ss + frac);
    }
    if (!times.length) return;
    const text = line.replace(/\[[^\]]*\]/g, '').trim();
    if (!text) return;
    times.forEach((t) => out.push({ t: t, text: text }));
  });
  out.sort((a, b) => a.t - b.t);
  return out;
}

function setNowBg(url) {
  const bg = $('#nowBg');
  if (!bg) return;
  if (url) bg.style.backgroundImage = 'url("' + String(url).replace(/"/g, '%22') + '")';
  else bg.style.backgroundImage = 'none';
}

function renderLyricEmpty(msg) {
  const box = $('#nowLyrics');
  if (!box) return;
  box.innerHTML = '<div class="ly-empty">' + esc(msg) + '</div>';
  box.scrollTop = 0;
  lyricLines = [];
  lyricIndex = -1;
}

function renderLyric() {
  const box = $('#nowLyrics');
  if (!box) return;
  let h = '<div class="ly-pad"></div>';
  lyricLines.forEach((l, i) => {
    h += '<div class="ly-line" data-i="' + i + '">' + esc(l.text) + '</div>';
  });
  h += '<div class="ly-pad"></div>';
  box.innerHTML = h;
  box.scrollTop = 0;
}

function syncLyric(forceScroll) {
  const box = $('#nowLyrics');
  const page = $('#nowPage');
  if (!box || !page || page.hidden) return;
  if (!lyricLines.length) return;
  const t = audio.currentTime || 0;
  let idx = -1;
  for (let i = 0; i < lyricLines.length; i++) {
    if (lyricLines[i].t <= t + 0.12) idx = i;
    else break;
  }
  if (idx === lyricIndex && !forceScroll) return;
  lyricIndex = idx;
  const nodes = box.querySelectorAll('.ly-line');
  for (let i = 0; i < nodes.length; i++) nodes[i].classList.toggle('on', i === idx);
  const cur = nodes[idx];
  if (!cur) return;
  const top = cur.offsetTop - box.clientHeight / 2 + cur.offsetHeight / 2;
  const target = Math.max(0, top);
  try { box.scrollTo({ top: target, behavior: 'smooth' }); }
  catch (e) { box.scrollTop = target; }
}

function nowTick() {
  const page = $('#nowPage');
  if (!page || page.hidden) return;
  $('#nowCur').textContent = fmt(audio.currentTime || 0);
  $('#nowDur').textContent = fmt(isFinite(audio.duration) ? audio.duration : 0);
  const p = (isFinite(audio.duration) && audio.duration > 0) ? (audio.currentTime / audio.duration) : 0;
  $('#nowFill').style.width = (p * 100) + '%';
}

async function loadLyric(li) {
  if (!li) return;
  const d = li.dataset || {};
  const key = (d.source || '') + '|' + (d.srcId || '') + '|' + (d.hash || '') + '|' + (d.title || '');
  const nm = $('#nowName'), sg = $('#nowSinger');
  if (nm) nm.textContent = d.title || '';
  if (sg) sg.textContent = d.artist || '';
  if (key === lyricKey && lyricLines.length) return;
  lyricKey = key;
  renderLyricEmpty('歌词加载中…');
  setNowBg('');
  try {
    const r = await bridge('lyric', {
      source: d.source || 'kugou', srcId: d.srcId || '', hash: d.hash || '',
      title: d.title || '', artist: d.artist || '', duration: d.duration || ''
    });
    if (key !== lyricKey) return;
    if (r && r.pic) setNowBg(r.pic);
    const lines = parseLrc(r ? r.lrc : '');
    if (!lines.length) { renderLyricEmpty('这首歌暂时没有歌词'); return; }
    lyricLines = lines;
    lyricIndex = -1;
    renderLyric();
    syncLyric(true);
  } catch (e) {
    if (key !== lyricKey) return;
    renderLyricEmpty('歌词获取失败，点右上角可重试');
  }
}

function openNow() {
  const page = $('#nowPage');
  if (!page) return;
  if (!audio.src) { toast('先点一首歌开始播放'); return; }
  page.hidden = false;
  requestAnimationFrame(() => page.classList.add('show'));
  nowTick();
  lyricIndex = -1;
  setTimeout(() => syncLyric(true), 80);
}

function closeNow() {
  const page = $('#nowPage');
  if (!page) return;
  page.classList.remove('show');
  setTimeout(() => { page.hidden = true; }, 200);
}

(function bindNow() {
  const meta = document.querySelector('.np-meta');
  if (meta) meta.onclick = openNow;
  const back = $('#nowBack');
  if (back) back.onclick = closeNow;
  const np = $('#nowPlay');
  if (np) np.onclick = () => {
    if (!audio.src) return;
    if (audio.paused) { audio.play().then(updatePlayIcon).catch(() => {}); setTimeout(updatePlayIcon, 80); }
    else audio.pause();
  };
  const nn = $('#nowNext');
  if (nn) nn.onclick = () => next();
  const nv = $('#nowPrev');
  if (nv) nv.onclick = () => prev();
  const tr = $('#nowTrack');
  if (tr) tr.onclick = (e) => {
    if (!isFinite(audio.duration) || audio.duration <= 0) return;
    const r = tr.getBoundingClientRect();
    audio.currentTime = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)) * audio.duration;
    nowTick();
    lyricIndex = -1;
    syncLyric(true);
  };
  const rl = $('#nowReload');
  if (rl) rl.onclick = () => {
    lyricKey = '';
    lyricLines = [];
    if (currentRow) loadLyric(currentRow);
    else toast('还没有播放的歌曲');
  };
})();

msBind();
loadPlaylists();
loadCharts();
