(() => {
    'use strict';
    let project, pageID, started = false, icon, gridObserver, previous, editing = false, selectedID;
    const emit = body => { try { window.webkit?.messageHandlers?.lamStudio?.postMessage(body); } catch {} };
    const projectAppID = 'lam-studio-project';
    const findPage = id => project?.screens.find(page => page.id === id);
    const color = (value, fallback) => /^#[0-9a-f]{6}$/i.test(value || '') ? value : fallback;
    const n = (value, fallback = 0) => Number.isFinite(value) ? Math.min(2400, Math.max(0, value)) : fallback;
    const selected = () => findPage(pageID) || project?.screens[0];

    function render(target) {
        const page = selected();
        if (!page) { target.textContent = 'Aucun écran dans ce projet.'; return; }
        const w = Math.max(1, n(page.w, 390)), h = Math.max(1, n(page.h, 844));
        const surface = document.createElement('div');
        surface.className = 'lam-project-screen';
        surface.setAttribute('role', 'group');
        surface.setAttribute('aria-label', page.name || 'Maquette');
        // The safe viewport is already shorter than the simulated device. Do not fit the
        // full device aspect ratio a second time: that letterboxes the editor canvas.
        const unit = { x: Math.max(1, target.clientWidth) / w, y: Math.max(1, target.clientHeight) / h };
        const frame = target.getBoundingClientRect();
        const visual = { x: frame.width / Math.max(1, target.clientWidth) || 1,
                         y: frame.height / Math.max(1, target.clientHeight) || 1 };
        const bg = color(page.bg, '#f5effa');
        const rgb = bg.slice(1).match(/.{2}/g).map(channel => {
            const value = Number.parseInt(channel, 16) / 255;
            return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
        });
        const light = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2] >= 0.179;
        const shell = target.closest('.lam-studio-project-active');
        shell?.style.setProperty('--lam-project-background', bg);
        shell?.classList.toggle('lam-project-light-chrome', light);
        surface.style.backgroundColor = bg;
        for (const layer of page.elements || []) {
            const linked = !editing && layer.kind === 'button' && !!findPage(layer.to);
            const el = document.createElement(linked ? 'button' : 'div');
            el.className = 'lam-project-layer';
            if (linked) el.type = 'button';
            const style = el.style;
            style.left = n(layer.x) / w * 100 + '%';
            style.top = n(layer.y) / h * 100 + '%';
            style.width = n(layer.w) / w * 100 + '%';
            style.height = n(layer.h) / h * 100 + '%';
            style.fontSize = n(layer.font, 22) * Math.min(unit.x, unit.y) + 'px';
            if (layer.kind === 'text') {
                style.justifyContent = 'flex-start';
                style.color = color(layer.color, '#2b223b');
                el.textContent = String(layer.text || '');
            } else {
                style.backgroundColor = color(layer.color, '#7e51c8');
                style.borderRadius = layer.kind === 'circle' ? '50%' : (layer.kind === 'button' ? '12px' : '9px');
                if (layer.kind === 'button') {
                    style.color = color(layer.ink, '#ffffff');
                    el.textContent = String(layer.text || '');
                }
            }
            if (typeof layer.imageJPEG === 'string' && /^[A-Za-z0-9+/]+={0,2}$/.test(layer.imageJPEG)) {
                const picture = document.createElement('img');
                picture.alt = '';
                picture.src = 'data:image/jpeg;base64,' + layer.imageJPEG;
                el.prepend(picture);
            }
            if (linked) el.addEventListener('click', () => {
                pageID = layer.to;
                render(target);
                emit({ type: 'page', id: pageID });
            });
            if (editing) {
                if (selectedID === layer.id) el.classList.add('lam-layer-selected');
                el.classList.add('lam-layer-editable');
                let point;
                el.addEventListener('pointerdown', e => {
                    if (e.button !== 0 || !e.isPrimary) return;
                    el.setPointerCapture(e.pointerId);
                    point = [e.clientX, e.clientY];
                });
                el.addEventListener('pointermove', e => {
                    if (!point) return;
                    el.style.transform = 'translate(' + (e.clientX - point[0]) / visual.x + 'px,' + (e.clientY - point[1]) / visual.y + 'px)';
                });
                el.addEventListener('pointercancel', () => { el.style.transform = ''; point = undefined; });
                el.addEventListener('pointerup', e => {
                    if (!point) return;
                    const dx = (e.clientX - point[0]) / (unit.x * visual.x);
                    const dy = (e.clientY - point[1]) / (unit.y * visual.y);
                    point = undefined;
                    el.style.transform = '';
                    if (Math.hypot(dx, dy) < 5) { emit({ type: 'select', id: layer.id }); return; }
                    emit({ type: 'move', id: layer.id,
                           x: Math.max(0, Math.min(w - layer.w, layer.x + dx)),
                           y: Math.max(0, Math.min(h - layer.h, layer.y + dy)) });
                });
            }
            surface.append(el);
        }
        if (editing) surface.addEventListener('click', e => { if (e.target === surface) emit({type:'clear'}); });
        target.replaceChildren(surface);
    }

    function updateIcon() {
        if (!project) return;
        const grid = document.querySelector('.app-grid.page-1');
        if (!grid) return;
        if (!icon?.isConnected) {
            icon = document.createElement('div');
            icon.className = 'app-icon lam-studio-icon';
            icon.setAttribute('role', 'button');
            icon.tabIndex = 0;
            const glyph = document.createElement('div');
            glyph.textContent = '◇';
            const label = document.createElement('span');
            icon.append(glyph, label);
            icon.addEventListener('click', () => window.openApp(projectAppID));
            icon.addEventListener('keydown', e => {
                if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); window.openApp(projectAppID); }
            });
            const slot = [...grid.querySelectorAll('.grid-slot.empty')].find(el => !el.children.length);
            (slot || document.querySelector('.iphone-screen')).append(icon);
            if (!slot) icon.classList.add('lam-studio-icon-float');
        }
        icon.setAttribute('aria-label', project.name);
        icon.querySelector('span').textContent = project.name;
    }

    function apply(input) {
        if (!input?.project || !Array.isArray(input.project.screens)) return;
        const first = !project;
        const old = previous;
        project = input.project;
        editing = input.editing === true;
        selectedID = input.selectedID;
        if (first || old?.screenID !== input.screenID || old?.editing !== input.editing || !findPage(pageID)) {
            pageID = input.screenID || project.screens[0]?.id;
        }
        previous = input;
        if (!started) return;
        updateIcon();
        const active = document.querySelector('#generic-app-view.lam-studio-project-active.active');
        const shouldOpen = input.show !== false;
        if (shouldOpen && (first || old?.show === false) && !active) window.openApp(projectAppID);
        else if (!shouldOpen && active) window.closeApp();
        else if (active) render(active.querySelector('.app-main-content'));
    }

    function music(target) {
        target.innerHTML = '<section class="lam-music"><h1>Musique</h1><p>Bibliothèque de démonstration</p>' +
            '<div class="lam-music-art" aria-hidden="true">♫</div><h2>Démo locale</h2>' +
            '<progress max="8" value="0" aria-label="Progression"></progress>' +
            '<button type="button">Écouter</button></section>';
        const button = target.querySelector('button'), progress = target.querySelector('progress');
        let audio, timer, startTime, position = 0;
        function stop(reset = false) {
            clearInterval(timer); timer = undefined;
            if (audio) { audio.close().catch(() => {}); audio = undefined; }
            if (reset) position = 0;
            progress.value = position;
            button.textContent = 'Écouter';
        }
        button.addEventListener('click', () => {
            if (audio) { stop(); return; }
            const Context = window.AudioContext || window.webkitAudioContext;
            if (!Context) { button.textContent = 'Audio indisponible'; return; }
            audio = new Context();
            audio.resume().catch(() => stop());
            startTime = audio.currentTime - position;
            const notes = [261.63, 329.63, 392, 523.25, 392, 329.63, 293.66, 261.63];
            notes.forEach((frequency, index) => {
                if (index + 0.8 <= position) return;
                const wave = audio.createOscillator(), gain = audio.createGain();
                const at = Math.max(audio.currentTime, startTime + index);
                wave.frequency.value = frequency;
                gain.gain.setValueAtTime(0.06, at);
                gain.gain.exponentialRampToValueAtTime(0.001, at + 0.75);
                wave.connect(gain); gain.connect(audio.destination);
                wave.start(at); wave.stop(at + 0.76);
            });
            button.textContent = 'Pause';
            timer = setInterval(() => {
                if (!button.isConnected || !target.closest('.app-view.active.music-active')) { stop(true); return; }
                position = Math.max(0, audio.currentTime - startTime); progress.value = position;
                if (position >= 8) stop(true);
            }, 100);
        });
    }

    window.lamStudioPhone = { apply, render, music };
    function start() {
        started = true;
        const root = document.querySelector('.app-grid-container');
        if (root) {
            gridObserver = new MutationObserver(() => { if (!icon?.isConnected) updateIcon(); });
            gridObserver.observe(root, { childList: true });
        }
        const active = document.getElementById('generic-app-view');
        if (active) {
            let last = false;
            new MutationObserver(() => {
                const visible = active.classList.contains('active') && active.classList.contains('lam-studio-project-active');
                if (visible !== last) { last = visible; emit({type:'visibility',visible}); }
            }).observe(active,{attributes:true,attributeFilter:['class']});
        }
        if (window.__lamStudioInitialBase64) {
            const bytes = Uint8Array.from(atob(window.__lamStudioInitialBase64), ch => ch.charCodeAt(0));
            apply(JSON.parse(new TextDecoder().decode(bytes)));
            delete window.__lamStudioInitialBase64;
        } else if (project) {
            updateIcon();
            window.openApp(projectAppID);
        }
        // A preloaded WKWebView has no onscreen animation frames yet.
        // The bridge is usable once the local DOM and its handlers are installed.
        emit({ type: 'ready' });
    }
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start, { once: true });
    else start();
})();
