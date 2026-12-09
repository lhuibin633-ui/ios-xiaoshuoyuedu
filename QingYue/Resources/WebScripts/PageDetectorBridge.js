(function () {
  if (window.__qyDetectorInstalled) return;
  window.__qyDetectorInstalled = true;

  function markComputedHiddenNodes(root) {
    try {
      var prev = root.querySelectorAll('[data-qy-hidden]');
      for (var p = 0; p < prev.length; p++) {
        prev[p].removeAttribute('data-qy-hidden');
      }
      var all = root.querySelectorAll('p, span, div, i, b, em, strong, font, section, article, li, dd');
      var limit = Math.min(all.length, 4000);
      for (var i = 0; i < limit; i++) {
        var el = all[i];
        if (!el || el.children.length > 6) continue;
        var text = (el.textContent || '').trim();
        if (!text) continue;
        var cs = window.getComputedStyle(el);
        if (!cs) continue;
        var fontSize = parseFloat(cs.fontSize || '14');
        var opacity = parseFloat(cs.opacity || '1');
        var indent = parseFloat(cs.textIndent || '0');
        var left = parseFloat(cs.left || '0');
        if (
          cs.display === 'none' ||
          cs.visibility === 'hidden' ||
          opacity === 0 ||
          fontSize === 0 ||
          indent <= -200 ||
          (cs.position !== 'static' && left <= -200)
        ) {
          el.setAttribute('data-qy-hidden', '1');
        }
      }
    } catch (_) {}
  }

  function snapshotDocument() {
    var body = document.body;
    if (!body) return null;
    markComputedHiddenNodes(body);
    var textSample = (body.innerText || body.textContent || '').trim().slice(0, 3200);
    var html = document.documentElement ? document.documentElement.outerHTML : '';
    return {
      url: window.location.href || '',
      title: document.title || '',
      charset: document.characterSet || 'utf-8',
      textSample: textSample,
      html: html
    };
  }

  window.__qySnapshotDocument = snapshotDocument;

  window.__qyTriggerDetect = function () {
    try {
      if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.qyPageSnapshot) {
        return;
      }
      var snap = snapshotDocument();
      if (!snap || !snap.html) return;
      // 限制单次快照体积，避免超大非小说页拖慢 IPC
      if (snap.html.length > 2500000) {
        snap.html = snap.html.slice(0, 2500000);
      }
      window.webkit.messageHandlers.qyPageSnapshot.postMessage(snap);
    } catch (_) {}
  };
})();
