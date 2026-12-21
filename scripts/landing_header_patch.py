"""Docs-style header for the exported landing page (priv/static/landing/home.html).

Adds the full logo, a System/Light/Dark switch and a Log in button to the Astro
export's nav. The page's own script already drives every `.theme-switch button`
(cookie `theme`), so the header switch needs no extra JS. Idempotent: run it on
an already patched page and nothing changes. sync_canonical_landing.py calls it
after each export; run it by hand with `python3 scripts/landing_header_patch.py`.
"""
from pathlib import Path

MARK = "<!-- td-header-patch -->"

BRAND_OLD = '<header class="nav" data-nav><div class="wrap"><a class="brand" href="/">Thamani Dawa</a>'
BRAND_NEW = ('<header class="nav" data-nav><div class="wrap"><a class="brand" href="/" aria-label="Thamani Dawa home">'
             '<img src="/images/logo-transparent.png" alt="Thamani Dawa" width="205" height="32"></a>')

ICON = '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{}</svg>'
THEME = (
    '<div class="theme-switch hdr-thm" role="group" aria-label="Theme">'
    '<button type="button" data-theme="system" aria-label="Use system theme" title="System" aria-pressed="true">'
    + ICON.format('<rect x="3" y="4" width="18" height="12" rx="1"/><path d="M8 20h8M12 16v4"/>') + '</button>'
    '<button type="button" data-theme="light" aria-label="Use light theme" title="Light">'
    + ICON.format('<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>') + '</button>'
    '<button type="button" data-theme="dark" aria-label="Use dark theme" title="Dark">'
    + ICON.format('<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>') + '</button>'
    '</div>'
)
LOGIN_OLD = '<a class="nav-link nav-login" href="/login">Log in</a>'
LOGIN_NEW = THEME + LOGIN_OLD

B = "body[data-landing=merged]"
STYLE = MARK + "<style>" + "".join([
    f"{B} .nav .brand{{display:inline-flex;align-items:center;flex:none}}",
    f"{B} .nav .brand img{{display:block;height:30px;width:auto}}",
    f"{B} .hdr-thm{{display:inline-flex;align-items:center;gap:2px;height:32px;padding:2px;border:1px solid var(--m-line);background:light-dark(#efeff0,#1a1c1b)}}",
    f"{B} .hdr-thm button{{width:28px;height:26px;padding:0;border:0;background:transparent;color:var(--m-muted);display:inline-flex;align-items:center;justify-content:center;cursor:pointer}}",
    f"{B} .hdr-thm button:hover{{color:var(--m-ink)}}",
    f"{B} .hdr-thm button[aria-pressed=true]{{background:light-dark(#fff,#2b2d2c);color:var(--m-ink);box-shadow:inset 0 0 0 1px var(--m-line)}}",
    "@media (width>900px){",
    f"{B} .nav-r>.hdr-thm{{margin-left:auto;margin-right:12px}}",
    f"{B} .nav-r>.nav-login{{margin-left:0;margin-right:8px;height:32px;padding:0 14px;display:inline-flex;align-items:center;background:light-dark(#ececee,#262827);color:var(--m-ink)}}",
    f"{B} .nav-r>.nav-login:hover{{background:light-dark(#e2e2e5,#303231);color:var(--m-ink)}}",
    "}",
    "@media (width<=900px){",
    f"{B} .nav .brand img{{height:24px}}",
    f"{B} .nav-r>.hdr-thm{{display:flex;margin:8px 16px;height:40px}}",
    f"{B} .nav-r>.hdr-thm button{{flex:1;height:34px}}",
    "}",
]) + "</style>"


def patch(html: str) -> str:
    if MARK in html:
        return html
    for old in (BRAND_OLD, LOGIN_OLD, "</head>"):
        if html.count(old) != 1:
            raise SystemExit(f"landing_header_patch: expected one {old!r} in the export")
    return (html.replace(BRAND_OLD, BRAND_NEW)
                .replace(LOGIN_OLD, LOGIN_NEW)
                .replace("</head>", STYLE + "</head>"))


if __name__ == "__main__":
    p = Path(__file__).resolve().parents[1] / "priv/static/landing/home.html"
    p.write_text(patch(p.read_text(encoding="utf8")), encoding="utf8")
    print("Patched", p)
