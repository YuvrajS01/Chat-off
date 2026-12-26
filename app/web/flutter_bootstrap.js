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
// Everything comes from this server, including emoji and other scripts' fonts.
_flutter.loader.load({ config: { fontFallbackBaseUrl: 'fonts/', canvasKitBaseUrl: 'canvaskit/' } });
