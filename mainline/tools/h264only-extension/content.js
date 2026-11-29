// Make the page believe this browser cannot play VP8/VP9/AV1, like the h264ify extension does. YouTube then
// asks for H.264 (avc1), which ffmpeg decodes much cheaper on the A53 cores than software VP9.
// Page-world objects are reached through wrappedJSObject and replaced with exportFunction (works under the page's CSP).
(function () {
	const w = window.wrappedJSObject;
	const bad = (t) => typeof t === "string" && /vp0?9|vp8|av0?1/i.test(t);

	const MS = w.MediaSource;
	if (MS && MS.isTypeSupported) {
		const orig = MS.isTypeSupported;
		exportFunction(function (t) { return bad(t) ? false : orig.call(MS, t); }, MS, { defineAs: "isTypeSupported" });
	}

	const P = w.HTMLMediaElement && w.HTMLMediaElement.prototype;
	if (P && P.canPlayType) {
		const orig = P.canPlayType;
		exportFunction(function (t) { return bad(t) ? "" : orig.call(this, t); }, P, { defineAs: "canPlayType" });
	}

	const mc = w.navigator && w.navigator.mediaCapabilities;
	if (mc && mc.decodingInfo) {
		const orig = mc.decodingInfo;
		exportFunction(function (cfg) {
			const t = cfg && cfg.video && cfg.video.contentType;
			if (bad(t))
				return w.Promise.resolve(cloneInto({ supported: false, smooth: false, powerEfficient: false }, w));
			return orig.call(mc, cfg);
		}, mc, { defineAs: "decodingInfo" });
	}
})();
