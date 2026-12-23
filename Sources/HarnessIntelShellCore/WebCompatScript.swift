import Foundation

/// Injected into the Harness page to work around missing CSS Anchor Positioning
/// support in older WebKit builds (macOS 13-15). When the web engine natively
/// supports `anchor-name` / `position-anchor`, the script exits immediately.
public enum HarnessWebCompatScript {
    public static let anchorFallback = #"""
(() => {
  if (window.__DSH_ANCHOR_FALLBACK__) return;
  window.__DSH_ANCHOR_FALLBACK__ = true;
  try {
    if (window.CSS && CSS.supports && (CSS.supports('anchor-name: --probe') || CSS.supports('position-anchor: --probe'))) {
      return;
    }
  } catch (_) {}

  const MENU_SELECTOR = '[data-menu-material], [data-model-menu]';
  const EDGE = 12;
  let scheduled = false;
  let fallbackTimer = 0;
  let cacheDirty = true;
  let anchorCache = new Map();
  let lastTrigger = null;

  function styleText(el) {
    return el && el.getAttribute ? el.getAttribute('style') || '' : '';
  }

  function positionAnchorOf(el) {
    if (!el || !el.style) return '';
    const prop = el.style.positionAnchor;
    if (prop) return String(prop).trim();
    const m = styleText(el).match(/position-anchor\s*:\s*(--[A-Za-z0-9_-]+)/);
    return m ? m[1] : '';
  }

  function anchorNameOf(el) {
    if (!el || !el.style) return '';
    const prop = el.style.anchorName;
    if (prop) return String(prop).trim();
    const m = styleText(el).match(/anchor-name\s*:\s*(--[A-Za-z0-9_-]+)/);
    return m ? m[1] : '';
  }

  function isUsable(el) {
    if (!el || !el.isConnected) return false;
    const rect = el.getBoundingClientRect();
    if (rect.width === 0 && rect.height === 0) {
      // Context-menu anchors are zero-sized at the pointer location.
      return el.style && el.style.position === 'fixed';
    }
    const cs = getComputedStyle(el);
    return cs.display !== 'none' && cs.visibility !== 'hidden';
  }

  function refreshAnchorCache() {
    const next = new Map();
    const all = document.querySelectorAll('*');
    for (let i = 0; i < all.length; i += 1) {
      const el = all[i];
      if (!el.style) continue;
      const name = anchorNameOf(el);
      if (!name) continue;
      const current = next.get(name);
      if (!current || (!isUsable(current) && isUsable(el))) next.set(name, el);
    }
    anchorCache = next;
    cacheDirty = false;
  }

  function lookupAnchorByName(name) {
    if (cacheDirty) refreshAnchorCache();
    let anchor = anchorCache.get(name);
    if (anchor && anchor.isConnected && anchorNameOf(anchor) === name) return anchor;
    refreshAnchorCache();
    anchor = anchorCache.get(name);
    return anchor && anchor.isConnected ? anchor : null;
  }

  function findAnchor(menu) {
    const anchorName = positionAnchorOf(menu);
    if (anchorName) {
      const byName = lookupAnchorByName(anchorName);
      if (byName && byName !== menu && !menu.contains(byName)) return byName;
    }
    // ModelSelect and a few other surfaces link trigger/menu by a shared CSS custom property.
    const tokens = ['--dsh-model-anchor', '--dsh-font-notice-anchor', '--dsh-stat-anchor'];
    for (const token of tokens) {
      const value = menu.style.getPropertyValue(token);
      if (!value) continue;
      const candidates = Array.from(document.querySelectorAll('*')).filter(el => {
        if (el === menu || !el.style) return false;
        if (el.style.getPropertyValue(token) !== value) return false;
        if (menu.contains(el) || el.contains(menu)) return false;
        const rect = el.getBoundingClientRect();
        return rect.width > 0 || rect.height > 0;
      });
      if (candidates.length > 0) {
        const preferred = candidates.find(el => el.tagName === 'BUTTON' || el.getAttribute('aria-haspopup'))
          || candidates.find(el => el.querySelector && el.querySelector('button'))
          || candidates[0];
        return preferred;
      }
    }
    // Menus opened through an external anchorRef (for example the workspace
    // picker) set anchor-name via CSSStyleDeclaration.setProperty, which older
    // WebKit drops. Pair them with the expanded trigger or the most recent
    // pointer/keyboard trigger instead.
    const expandedTriggers = Array.from(document.querySelectorAll('[aria-haspopup="menu"][aria-expanded="true"], [aria-controls][aria-expanded="true"]'))
      .filter(el => !menu.contains(el) && !el.closest('[data-menu-material]') && isUsable(el));
    if (expandedTriggers.length > 0) {
      if (lastTrigger && expandedTriggers.indexOf(lastTrigger) !== -1) return lastTrigger;
      if (menu.id) {
        const byControl = expandedTriggers.find(el => el.getAttribute('aria-controls') === menu.id);
        if (byControl) return byControl;
      }
      return expandedTriggers[expandedTriggers.length - 1];
    }
    if (lastTrigger && lastTrigger.isConnected && isUsable(lastTrigger)
      && !lastTrigger.closest('[data-menu-material]')) {
      return lastTrigger;
    }
    return null;
  }

  function rememberTrigger(event) {
    const target = event.target && event.target.closest
      ? event.target.closest('button, [role="button"], [aria-haspopup]')
      : null;
    if (target) lastTrigger = target;
  }

  function clamp(value, min, max) {
    return Math.min(Math.max(value, min), Math.max(min, max));
  }

  function applyBox(style, left, top, width, height) {
    style.setProperty('position', 'fixed', 'important');
    style.setProperty('left', Math.round(left) + 'px', 'important');
    style.setProperty('top', Math.round(top) + 'px', 'important');
    style.setProperty('right', 'auto', 'important');
    style.setProperty('bottom', 'auto', 'important');
    style.setProperty('margin', '0', 'important');
    if (width !== undefined) {
      style.setProperty('width', Math.round(width) + 'px', 'important');
      style.setProperty('height', Math.round(height) + 'px', 'important');
    }
  }

  function place(menu, anchor) {
    if (!menu.isConnected) return;
    const cs = getComputedStyle(menu);
    if (cs.display === 'none' || cs.visibility === 'hidden') return;
    const anchorRect = anchor.getBoundingClientRect();
    const menuRect = menu.getBoundingClientRect();
    const vw = document.documentElement.clientWidth || window.innerWidth;
    const vh = document.documentElement.clientHeight || window.innerHeight;
    const maxWidth = Math.max(0, vw - EDGE * 2);
    const width = Math.min(menuRect.width, maxWidth);
    const height = menuRect.height;
    const maxHeight = Math.max(0, vh - EDGE * 2);
    const isModel = menu.hasAttribute('data-model-menu');
    const side = menu.getAttribute('data-anchor-side') || (isModel ? 'top' : 'bottom');
    const align = menu.getAttribute('data-anchor-align') || (isModel ? 'end' : 'start');
    const gap = isModel ? 8 : 4;
    let left = anchorRect.left;
    let top = anchorRect.bottom + gap;

    if (side === 'right') {
      const rightCandidate = anchorRect.right + gap;
      const leftCandidate = anchorRect.left - gap - width;
      if (rightCandidate + width <= vw - EDGE) left = rightCandidate;
      else if (leftCandidate >= EDGE) left = leftCandidate;
      else left = clamp(rightCandidate, EDGE, vw - EDGE - width);
      top = align === 'end' ? anchorRect.bottom - height : anchorRect.top;
    } else {
      const below = anchorRect.bottom + gap;
      const above = anchorRect.top - gap - height;
      const canBelow = below + height <= vh - EDGE;
      const canAbove = above >= EDGE;
      if (side === 'top') {
        top = canAbove ? above : (canBelow ? below : clamp(above, EDGE, vh - EDGE - height));
      } else {
        top = canBelow ? below : (canAbove ? above : clamp(below, EDGE, vh - EDGE - height));
      }
      if (align === 'end') left = anchorRect.right - width;
      else left = anchorRect.left;
    }

    // A tall menu may need to scroll within the viewport.
    let effectiveHeight = height;
    if (height > maxHeight) {
      effectiveHeight = maxHeight;
      menu.style.setProperty('max-height', Math.round(maxHeight) + 'px', 'important');
      menu.style.setProperty('overflow-y', 'auto', 'important');
    }

    left = clamp(left, EDGE, vw - EDGE - width);
    top = clamp(top, EDGE, vh - EDGE - effectiveHeight);

    const style = menu.style;
    applyBox(style, left, top);
    style.setProperty('max-width', Math.round(maxWidth) + 'px', 'important');
    if (menu.hasAttribute('data-match-anchor-width')) {
      style.setProperty('min-width', Math.round(Math.min(anchorRect.width, maxWidth)) + 'px', 'important');
    }

    // macOS menu backing paints an opaque layer behind the translucent surface.
    const backingKey = style.getPropertyValue('--dsh-menu-anchor');
    if (backingKey) {
      const backings = document.querySelectorAll('[data-menu-backing]');
      for (let i = 0; i < backings.length; i += 1) {
        const backing = backings[i];
        if (backing.style.getPropertyValue('--dsh-menu-anchor') !== backingKey) continue;
        const bcs = getComputedStyle(backing);
        if (bcs.display === 'none') continue;
        applyBox(backing.style, left, top, width, effectiveHeight);
      }
    }
  }

  function repositionAll() {
    const candidates = document.querySelectorAll(MENU_SELECTOR);
    for (let i = 0; i < candidates.length; i += 1) {
      const menu = candidates[i];
      if (!menu.isConnected || menu.hasAttribute('data-menu-backing')) continue;
      const anchored = menu.hasAttribute('data-model-menu') || positionAnchorOf(menu) !== ''
        || menu.style.getPropertyValue('--dsh-model-anchor') !== '';
      if (!anchored) continue;
      const anchor = findAnchor(menu);
      if (anchor) place(menu, anchor);
    }
  }

  function runScheduled() {
    if (!scheduled) return;
    if (fallbackTimer) {
      clearTimeout(fallbackTimer);
      fallbackTimer = 0;
    }
    scheduled = false;
    repositionAll();
  }

  function schedule() {
    if (scheduled) return;
    scheduled = true;
    if (typeof requestAnimationFrame === 'function') requestAnimationFrame(runScheduled);
    // WKWebView may throttle rAF while the view is hidden or offscreen.
    fallbackTimer = setTimeout(runScheduled, 60);
  }

  const observer = new MutationObserver(mutations => {
    let structural = false;
    for (const mutation of mutations) {
      if (mutation.type === 'childList') {
        structural = true;
        break;
      }
    }
    if (structural) cacheDirty = true;
    schedule();
  });
  const startObserving = () => {
    if (!document.body) return;
    observer.observe(document.body, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ['data-anchor-side', 'data-anchor-align', 'data-match-anchor-width', 'hidden'],
    });
    schedule();
  };
  if (document.body) startObserving();
  else document.addEventListener('DOMContentLoaded', startObserving, { once: true });

  document.addEventListener('scroll', schedule, true);
  window.addEventListener('resize', schedule);
  document.addEventListener('pointerdown', rememberTrigger, true);
  document.addEventListener('click', event => {
    rememberTrigger(event);
    schedule();
  }, true);
  document.addEventListener('keydown', event => {
    if (event.key === 'Enter' || event.key === ' ' || event.key === 'ArrowDown') {
      const active = document.activeElement && document.activeElement.closest
        ? document.activeElement.closest('button, [role="button"], [aria-haspopup]')
        : null;
      if (active) lastTrigger = active;
    }
    schedule();
  }, true);
})();
"""#
}
