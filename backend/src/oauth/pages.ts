import type { ConsentDescription } from '@cloudflare/workers-oauth-provider';

export const APPLE_NOT_CONFIGURED = 'Sign in with Apple is not configured yet';

export const escapeHtml = (v: string) => v.replace(/[&<>"']/g, (ch) => `&#${ch.charCodeAt(0)};`);

const STYLE = `body{font:16px/1.5 -apple-system,system-ui,sans-serif;max-width:30rem;margin:3rem auto;padding:0 1rem;color:#111;background:#fff}
h1{font-size:1.4rem;line-height:1.3}button{font:inherit;padding:.6rem 1rem;border-radius:.6rem;border:1px solid #111;background:#111;color:#fff;cursor:pointer}
button.secondary{background:transparent;color:inherit}.warn{background:#fff4e5;padding:.6rem .8rem;border-radius:.6rem}
fieldset{border:1px dashed #999;border-radius:.6rem;margin-top:1.5rem}input{font:inherit;padding:.4rem;margin-left:.4rem}
@media (prefers-color-scheme:dark){body{background:#111;color:#eee}button{background:#eee;color:#111;border-color:#eee}.warn{background:#3a2a10}}`;

function layout(title: string, body: string): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${escapeHtml(title)}</title><style>${STYLE}</style></head><body>${body}</body></html>`;
}

export function consentPage(d: ConsentDescription, handle: string, devAuth: boolean, appleConfigured = true): string {
  const name = escapeHtml(d.clientName);
  const origin = d.clientDomain
    ? `Published by <strong>${escapeHtml(d.clientDomain)}</strong>.`
    : 'This app registered itself, so its name is not verified.';
  const loopback = d.redirectIsLoopback
    ? '<p class="warn"><strong>This sends access to an app on your computer.</strong> Continue only if you just started connecting Eddy from it.</p>'
    : '';
  const apple = appleConfigured
    ? ''
    : `<p class="warn"><strong>${APPLE_NOT_CONFIGURED}.</strong> This Eddy server cannot sign you in on the web until its owner adds the Apple web credentials. To connect Claude Code now, create an API key in the Eddy app (Settings, Claude) instead.</p>`;
  const dev = devAuth
    ? '<fieldset><legend>Development sign-in</legend><label>Apple subject<input name="dev_sub" autocomplete="off"></label><p><button name="decision" value="approve" class="secondary">Dev sign-in</button></p></fieldset>'
    : '';
  return layout(
    `Connect ${d.clientName} to Eddy`,
    `<h1>Allow ${name} to use your Eddy training data?</h1>
<p>${origin} Access will be sent to <strong>${escapeHtml(d.redirectHost)}</strong>.</p>${loopback}${apple}
<p>${name} will be able to read your workouts, recovery and plans, and create or change planned workouts, routines and training preferences.</p>
<form method="post">
<input type="hidden" name="handle" value="${escapeHtml(handle)}">
<p><button name="decision" value="approve">Continue with Apple</button> <button name="decision" value="deny" class="secondary">Deny</button></p>
${dev}
</form>`,
  );
}

export function messagePage(title: string, message: string): string {
  return layout(title, `<h1>${escapeHtml(title)}</h1><p>${escapeHtml(message)}</p>`);
}

export function htmlResponse(html: string, status = 200, headers: Headers = new Headers()): Response {
  headers.set('Content-Type', 'text/html; charset=utf-8');
  // No page here may be framed (clickjacking); they load nothing external. No form-action: browsers apply it to the
  // redirect after the POST, which goes to Apple or the client's callback.
  headers.set('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'");
  headers.set('X-Frame-Options', 'DENY');
  headers.set('Cache-Control', 'no-store');
  return new Response(html, { status, headers });
}
