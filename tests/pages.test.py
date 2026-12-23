"""Opens the real pages in a browser. Needs the pages on localhost:8080 and n8n running."""
import sys, pathlib
from playwright.sync_api import sync_playwright
BASE, SHOTS = 'http://localhost:8080', pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else '.')
n = 0
def ok(name, cond):
    global n; print('PASS ' if cond else 'FAIL ', name); n += not cond
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={'width': 1200, 'height': 900}); bad = []
    pg.on('console', lambda m: m.type in ('error', 'warning') and bad.append(m.text)); pg.on('pageerror', lambda e: bad.append(str(e)))
    pg.goto(BASE + '/'); pg.get_by_role('button', name='Send').click()
    ok('empty form explains what is missing', pg.locator('.error').count() == 4)
    ok('cursor jumps to the first problem', pg.evaluate('document.activeElement.id') == 'service')
    pg.get_by_label('Your name').fill('Priya Nair'); pg.get_by_label('Email').fill('priya@example.com')
    pg.locator('.chip', has_text='Cleaning').click(); pg.get_by_label('Your question').fill('Is Saturday morning free for a cleaning, please?')
    ok('messages go away once fixed', pg.locator('.error').count() == 0)
    pg.screenshot(path=SHOTS / 'form.png'); pg.get_by_role('button', name='Send').dblclick(); pg.get_by_role('heading', name='We have your message').wait_for()
    ok('form reaches n8n and confirms', True); pg.screenshot(path=SHOTS / 'form-sent.png')
    pg.goto(BASE + '/inbox/'); ok('inbox is locked until the passcode is given', pg.get_by_label('Passcode').is_visible()); pg.screenshot(path=SHOTS / 'inbox-locked.png')
    ph = b.new_page(viewport={'width': 390, 'height': 844})
    for path, shot in (('/', 'phone-form.png'), ('/inbox/', 'phone-inbox.png')):
        ph.goto(BASE + path); ok(f'no sideways scrolling on a phone: {path}', ph.evaluate('document.documentElement.scrollWidth <= innerWidth')); ph.screenshot(path=SHOTS / shot)
    ok('no browser errors', not bad); bad and print(bad); b.close()
sys.exit(bool(n))
