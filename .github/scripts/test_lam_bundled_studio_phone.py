"""Offline mobile Chromium integration checks (not a substitute for WKWebView QA)."""
from pathlib import Path
from os import environ
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[2]
bundle = root / 'SarahIA/SarahIA/StudioPhone'
bridge = (bundle/'LAMBridge.js').read_text()
init = '''window.lamStudioHasProject = window.lamStudioStartInProject = true;
window.framesSeen = [];
window.webkit = {messageHandlers: {lamStudioViewport: {postMessage: v => window.framesSeen.push(v)}}};
''' + bridge

with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=environ.get('CHROMIUM_PATH'), args=['--no-sandbox'])
    ctx = browser.new_context(viewport={'width': 330, 'height': 540}, is_mobile=True, has_touch=True, offline=True)
    ctx.add_init_script(init)
    page = ctx.new_page()
    page.goto((bundle/'index.html').as_uri())
    page.wait_for_function("() => window.framesSeen.some(v => v.w > 0)")

    def swipe_home():
        box = page.locator('.iphone-screen > .home-indicator').bounding_box()
        x = box['x'] + box['width']/2
        y = box['y'] + box['height']/2
        session = ctx.new_cdp_session(page)
        session.send('Input.dispatchTouchEvent', {'type':'touchStart','touchPoints':[{'x':x,'y':y}]})
        for d in (10, 22, 38, 60, 90, 112):
            session.send('Input.dispatchTouchEvent', {'type':'touchMove','touchPoints':[{'x':x,'y':y-d}]})
        session.send('Input.dispatchTouchEvent', {'type':'touchEnd','touchPoints':[]})
        session.detach()
        page.wait_for_function("() => !document.querySelector('#generic-app-view').classList.contains('active')")

    v = page.evaluate('window.framesSeen.at(-1)')
    assert 0 < v['w'] < 1 and 0 < v['h'] < 1
    bar_y = page.locator('.iphone-screen > .home-indicator').bounding_box()['y']
    assert (v['y']+v['h'])*540 < bar_y
    swipe_home()
    page.wait_for_function("() => Object.keys(window.framesSeen.at(-1)).length === 0")
    for route,label in [('settings','Général'), ('imessage','Messages'), ('clock','Chronomètre'), ('contacts','Contacts')]:
        page.locator(f'.app-icon[data-app="{route}"]:visible').first.tap(force=True)
        page.locator('#generic-app-view').get_by_text(label,exact=True).first.wait_for()
        swipe_home()
    page.locator('.app-icon[data-app="lam-studio-project"]:visible').first.tap(force=True)
    page.wait_for_function("() => window.framesSeen.at(-1).w > 0")
    assert page.evaluate("window.activeApps.includes('lam-studio-project')")
    print('PASS: offline launch, native viewport alignment, four original apps, original Home swipe, project icon relaunch')
