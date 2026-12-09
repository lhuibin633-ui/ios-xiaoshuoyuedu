(function () {
  if (window.__qyDomConvertInstalled) return;
  window.__qyDomConvertInstalled = true;

  var origTextMap = new WeakMap();
  var SKIP_TAGS = {
    SCRIPT: true,
    STYLE: true,
    NOSCRIPT: true,
    TEXTAREA: true,
    INPUT: true,
    CODE: true,
    PRE: true,
    SVG: true,
    MATH: true
  };
  var isConverted = false;

  function collectTextNodes(root) {
    var nodes = [];
    if (!root) return nodes;
    var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: function (node) {
        var parent = node.parentElement;
        if (!parent) return NodeFilter.FILTER_REJECT;
        if (SKIP_TAGS[parent.tagName]) return NodeFilter.FILTER_REJECT;
        if (!node.nodeValue || !node.nodeValue.trim()) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
      }
    });
    var current;
    while ((current = walker.nextNode())) {
      nodes.push(current);
    }
    return nodes;
  }

  window.__qyConvertPageInPlace = async function () {
    if (!document.body) return 0;
    if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.qyConvertBatch) {
      return 0;
    }
    var nodes = collectTextNodes(document.body);
    if (nodes.length === 0) return 0;

    var originals = [];
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i];
      if (!origTextMap.has(n)) {
        origTextMap.set(n, n.nodeValue);
      }
      originals.push(origTextMap.get(n));
    }

    var chunkSize = 350;
    var changed = 0;
    for (var offset = 0; offset < originals.length; offset += chunkSize) {
      var slice = originals.slice(offset, offset + chunkSize);
      var converted = await window.webkit.messageHandlers.qyConvertBatch.postMessage({ texts: slice });
      if (!Array.isArray(converted) || converted.length !== slice.length) continue;
      for (var j = 0; j < converted.length; j++) {
        var targetNode = nodes[offset + j];
        if (targetNode && converted[j] !== targetNode.nodeValue) {
          targetNode.nodeValue = converted[j];
          changed++;
        }
      }
    }

    if (!window.__qyOrigDocTitle) {
      window.__qyOrigDocTitle = document.title;
    }
    if (window.__qyOrigDocTitle) {
      var titleRes = await window.webkit.messageHandlers.qyConvertBatch.postMessage({
        texts: [window.__qyOrigDocTitle]
      });
      if (Array.isArray(titleRes) && titleRes.length === 1) {
        document.title = titleRes[0];
      }
    }

    isConverted = true;
    return changed;
  };

  window.__qyRestorePageInPlace = function () {
    if (!document.body) return 0;
    var nodes = collectTextNodes(document.body);
    var restored = 0;
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i];
      if (origTextMap.has(n)) {
        var orig = origTextMap.get(n);
        if (orig !== undefined && n.nodeValue !== orig) {
          n.nodeValue = orig;
          restored++;
        }
      }
    }
    if (window.__qyOrigDocTitle !== undefined) {
      document.title = window.__qyOrigDocTitle;
    }
    isConverted = false;
    return restored;
  };

  window.__qyIsPageConverted = function () {
    return isConverted;
  };
})();
