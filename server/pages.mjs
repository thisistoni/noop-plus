// The two pages a person can see. No scripts, nothing loaded from elsewhere.
const esc = s => String(s).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`)
const ring = (() => {
  let o = ''
  for (let i = 0; i < 180; i++) {
    const d = Math.sqrt((i + .5) / 180), a = i * Math.PI * (3 - Math.sqrt(5))
    o += `<circle cx="${(100 + Math.cos(a) * d * 94).toFixed(1)}" cy="${(100 + Math.sin(a) * d * 94).toFixed(1)}" r="${(.8 + 2.2 * d ** 1.6).toFixed(1)}"${i % 13 === 3 ? ' fill="#6FA0FF"' : ''} style="animation-delay:${(d * .6).toFixed(2)}s"/>`
  }
  return `<svg viewBox="0 0 200 200" fill="#E9EEF5" aria-hidden="true">${o}</svg>`
})()
const page = (title, body) => `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="dark"><title>${esc(title)}</title><style>
*{box-sizing:border-box;margin:0}body{background:#000;color:#fff;font:17px/1.5 Geist,-apple-system,system-ui,"Segoe UI",sans-serif;min-height:100dvh;display:grid;place-items:center;padding:40px 24px}
main{width:100%;max-width:400px}svg{display:block;width:210px;margin:0 auto 40px}circle{transform-box:fill-box;transform-origin:center;animation:in .6s backwards cubic-bezier(.2,1.2,.4,1)}@keyframes in{from{transform:scale(0)}}
h1{font-size:30px;line-height:1.2;font-weight:500;letter-spacing:-.02em;margin-bottom:8px;text-wrap:balance}p{color:#a9afb9;margin-bottom:14px;text-wrap:pretty}b{color:#fff;font-weight:500}
input{width:100%;height:60px;border:0;border-radius:18px;background:#15181d;color:#fff;font:500 24px/1 ui-monospace,monospace;letter-spacing:.08em;text-align:center;text-transform:uppercase;margin:10px 0 12px}input::placeholder{color:#4a505a}
button{width:100%;height:56px;border:0;border-radius:28px;background:#fff;color:#000;font-family:inherit;font-size:17px;font-weight:600;cursor:pointer}:focus-visible{outline:2px solid #6fa0ff;outline-offset:3px}.bad{color:#ffa336}
@media(prefers-reduced-motion:reduce){circle{animation:none}}</style><main>${body}</main></html>`

export const home = linked => page('Noop+ server', ring + (linked
  ? `<h1>Your Noop+ server is running.</h1><p>Your iPhone is linked. Everything else happens in the app.</p>`
  : `<h1>Your Noop+ server is running.</h1><p>On your iPhone, open Noop+, then <b>Settings</b>, then <b>Your server</b>. Enter this page’s address and the code from the server’s log.</p>`))

export const authorize = (app, host, fields, problem) => page('Connect to Noop+', ring +
  `<h1>Let ${esc(app)} read your Noop+ data?</h1><p>It can look at your scores, readings, workouts and notes. It can’t change anything. You’ll go back to <b>${esc(host)}</b>.</p>` +
  (/^(localhost|127\.0\.0\.1|\[::1\])$/.test(host) ? '<p>This address is on your own computer. Only go on if you just started this yourself.</p>' : '') +
  `<form method="post" action="/authorize">${Object.entries(fields).map(([k, v]) => `<input type="hidden" name="${esc(k)}" value="${esc(v)}">`).join('')}` +
  `<p${problem ? ' class="bad" role="alert"' : ''}>${esc(problem ?? 'In Noop+, open Settings, Your server, Connect an AI app. It shows a code.')}</p>` +
  `<input name="code" aria-label="Code" placeholder="XXXXX-XXXXX" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" autofocus required><button>Connect</button></form>`)

export const message = (title, text) => page(title, `<h1>${esc(title)}</h1><p>${esc(text)}</p>`)
