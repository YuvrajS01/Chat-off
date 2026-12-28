{{flutter_js}}
{{flutter_build_config}}
// flutter_rust_bridge evaluates this one string to publish its module. Our copy
// of the module already does that itself (see tool/fetch_assets.sh), so skip the
// call and keep 'unsafe-eval' out of the content security policy.
window.Function = new Proxy(window.Function, {
  construct(target, args) {
    if (args.length === 1 && args[0] === 'window.wasm_bindgen = wasm_bindgen') return () => {};
    return Reflect.construct(target, args);
  },
});
addEventListener('flutter-first-frame', () => document.getElementById('loading')?.remove(), { once: true });
// Everything comes from this server, including emoji and other scripts' fonts.
// tool/build_web.sh replaces @BASE@ with this build's own address, which lets
// browsers keep the files for good.
const base = '@BASE@'.startsWith('/') ? '@BASE@' : '';
_flutter.loader.load({
  config: {
    fontFallbackBaseUrl: base + 'fonts/', canvasKitBaseUrl: base + 'canvaskit/',
    ...(base && { entrypointBaseUrl: base, assetBase: base }),
  },
});
// Opens without internet from the second visit on. See sw.js.
if (base && navigator.serviceWorker) {
  navigator.serviceWorker.register('/sw.js').then(() => navigator.serviceWorker.ready).then((r) => {
    const tell = () => r.active?.postMessage({ base, files: performance.getEntriesByType('resource').map((f) => new URL(f.name)).filter((u) => u.origin === location.origin).map((u) => u.pathname) });
    setTimeout(tell, 5000);
  }, () => {});
}
