window.MoonchanUtils = (function () {
  const DEFAULT_PROXY_HOST = 'proxy.moonchan.xyz';
  const EX_PROXY_HOST = 'ex.moonchan.xyz';
  const B58_ALPHABET = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

  function getProxyURL(rawUrl, proxyHost = DEFAULT_PROXY_HOST, referer = '') {
    const parsed = new URL(rawUrl);
    const originalHost = parsed.host;
    const originalProto = parsed.protocol.replace(':', '');
    const proxied = new URL(parsed.toString());
    proxied.protocol = 'https:';
    proxied.host = proxyHost;
    proxied.searchParams.set('proxy_host', originalHost);
    if (originalProto === 'http') proxied.searchParams.set('proxy_scheme', 'http');
    if (referer) proxied.searchParams.set('proxy_referer', referer);
    return proxied.toString();
  }

  function fetchWithProxy(rawUrl, init = {}, proxyHost = DEFAULT_PROXY_HOST) {
    return fetch(getProxyURL(rawUrl, proxyHost), init);
  }

  function parseRootDomain(hostname) {
    const parts = hostname.toLowerCase().split('.').filter(Boolean);
    if (parts.length <= 2) return parts.join('.');
    const multi = new Set(['co.uk', 'com.cn', 'net.cn', 'org.cn', 'co.jp', 'com.tw', 'com.hk']);
    const lastTwo = parts.slice(-2).join('.');
    return multi.has(lastTwo) && parts.length >= 3 ? parts.slice(-3).join('.') : lastTwo;
  }

  function encodeBase58(str) {
    const bytes = new TextEncoder().encode(str);
    if (!bytes.length) return '';
    let value = 0n;
    for (const b of bytes) value = (value << 8n) + BigInt(b);
    let out = '';
    while (value > 0n) {
      out = B58_ALPHABET[Number(value % 58n)] + out;
      value /= 58n;
    }
    for (const b of bytes) {
      if (b === 0) out = B58_ALPHABET[0] + out;
      else break;
    }
    return out;
  }

  async function runWithConcurrency(tasks, concurrency = 1) {
    const results = new Array(tasks.length);
    let next = 0;
    async function worker() {
      while (next < tasks.length) {
        const idx = next++;
        results[idx] = await tasks[idx]();
      }
    }
    const n = Math.max(1, Math.min(concurrency, tasks.length));
    await Promise.all(Array.from({ length: n }, () => worker()));
    return results;
  }

  async function copyText(text, btn) {
    if (!text) return;
    await navigator.clipboard.writeText(text);
    if (btn) {
      const old = btn.textContent;
      btn.textContent = '已复制 ✓';
      setTimeout(() => (btn.textContent = old), 1200);
    }
  }

  return {
    DEFAULT_PROXY_HOST,
    EX_PROXY_HOST,
    getProxyURL,
    fetchWithProxy,
    parseRootDomain,
    encodeBase58,
    runWithConcurrency,
    copyText,
  };
})();
