(() => {
    'use strict';
    window.lamStudioEmbedded = true;
    // The Studio never asks for the real device location.
    if (navigator.geolocation) {
        const denied = (_, error) => {
            if (typeof error === 'function') queueMicrotask(() => error({code: 1, message: 'Simulation hors ligne'}));
            return 0;
        };
        Object.defineProperty(navigator.geolocation, 'getCurrentPosition', { value: denied });
        Object.defineProperty(navigator.geolocation, 'watchPosition', { value: denied });
    }
    function bind() {
        const app = document.getElementById('generic-app-view');
        const container = document.querySelector('.iphone-screen');
        if (!app || !container) return;
        const switcher = document.getElementById('app-switcher');
        let previous = '';
        let pending = 0;
        function send() {
            pending = 0;
            const slot = app.querySelector('#lam-project-slot');
            const r = app.classList.contains('active') && !switcher?.classList.contains('active')
                ? slot?.getBoundingClientRect() : null;
            const w = innerWidth, h = innerHeight;
            const value = r && r.width && r.height && w && h
                ? {x:r.x/w, y:r.y/h, w:r.width/w, h:r.height/h} : {};
            const key = JSON.stringify(value);
            if (key !== previous) {
                previous = key;
                window.webkit?.messageHandlers?.lamStudioViewport?.postMessage(value);
            }
        }
        const update = () => { if (!pending) pending = requestAnimationFrame(send); };
        const attributes = new MutationObserver(update);
        attributes.observe(app, {attributes:true, attributeFilter:['class'], childList:true, subtree:true});
        if (switcher) attributes.observe(switcher, {attributes:true, attributeFilter:['class']});
        const resize = new ResizeObserver(update);
        resize.observe(container);
        addEventListener('resize', update);
        app.addEventListener('transitionend', update);
        update();
    }
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', bind, {once:true});
    else bind();
})();
