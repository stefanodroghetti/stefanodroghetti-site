#!/usr/bin/env bash
set -euo pipefail

echo "🔨 Building site from data.json..."

if [ ! -f "data.json" ]; then
    echo "❌ Errore: data.json non trovato!" >&2
    exit 1
fi

python3 - <<'PYTHON_SCRIPT'
import html
import json
import os
import re
import time
from datetime import datetime
from urllib.parse import quote

with open("data.json", "r", encoding="utf-8") as f:
    data = json.load(f)

if not isinstance(data, dict):
    raise ValueError("data.json deve contenere un oggetto JSON.")

embeds = {}
if os.path.exists("embeds.json"):
    with open("embeds.json", "r", encoding="utf-8") as f:
        loaded_embeds = json.load(f)
        if isinstance(loaded_embeds, dict):
            embeds = loaded_embeds

def esc(val):
    return html.escape("" if val is None else str(val), quote=True)

ALLOWED_TAG_RE = re.compile(r"&lt;(/?(?:em|i|strong|b))&gt;", re.IGNORECASE)
ALLOWED_LINK_RE = re.compile(
    r"&lt;a\s+href=(?:(?:&quot;|&#x27;)([^&\"']+)(?:&quot;|&#x27;)|([^\s&]+))(?:\s+[^&]*?)?&gt;(.*?)&lt;/a&gt;",
    re.IGNORECASE | re.DOTALL,
)

def normalize_url(raw_url):
    u = html.unescape(raw_url or "").strip()
    if not u:
        return "#"
    if u.startswith(("http://", "https://", "mailto:", "/")):
        return u
    if u.startswith("www."):
        return "https://" + u
    return "#"

def rich_text(val):
    escaped = esc(val)
    def _replace_link(match):
        href_raw = match.group(1) or match.group(2) or ""
        label_html = match.group(3) or ""
        safe_href = normalize_url(href_raw)
        if safe_href == "#":
            return label_html
        target = ' target="_blank" rel="noopener"' if safe_href.startswith(("http://", "https://")) else ""
        return f'<a href="{esc(safe_href)}"{target}>{label_html}</a>'

    escaped = ALLOWED_LINK_RE.sub(_replace_link, escaped)
    escaped = ALLOWED_TAG_RE.sub(lambda m: f"<{m.group(1).lower()}>", escaped)
    return escaped

site = data.get("site") if isinstance(data.get("site"), dict) else {}
settings = data.get("section_settings") if isinstance(data.get("section_settings"), dict) else {}

birth_date_str = str(site.get("birth_date") or "1970-01-01")
try:
    birth_date = datetime.strptime(birth_date_str, "%Y-%m-%d").date()
except ValueError:
    birth_date = datetime(1970, 1, 1).date()

today = datetime.now().date()
age = today.year - birth_date.year - ((today.month, today.day) < (birth_date.month, birth_date.day))

def section_cfg(key):
    cfg = settings.get(key)
    return cfg if isinstance(cfg, dict) else {}

def render_section(section_key, content_html, extra_class=""):
    cfg = section_cfg(section_key)
    if not cfg.get("visible", True):
        return ""
    title = rich_text(cfg.get("title") or section_key.capitalize())
    desc = str(cfg.get("description") or "").strip()
    desc_html = f'\n            <p class="section-desc">{rich_text(desc)}</p>' if desc else ""
    cls = f"{section_key} {extra_class}".strip()
    return (
        f'        <section class="{esc(cls)}" id="{esc(section_key)}">\n'
        f"            <h2>{title}</h2>{desc_html}\n"
        f"{content_html}"
        f"        </section>"
    )

def render_clean_list(items):
    if not isinstance(items, list):
        return ""
    rows = []
    for item in items:
        if not isinstance(item, dict) or not item.get("visible", True):
            continue
        url = str(item.get("url") or "#").strip()
        label = rich_text(item.get("label") or item.get("name") or item.get("id") or "Link")
        desc = str(item.get("description") or "").strip()
        desc_html = f'\n                    <span class="link-desc">{rich_text(desc)}</span>' if desc else ""
        target = ' target="_blank" rel="noopener"' if url.startswith(("http://", "https://")) else ""
        rows.append(
            f'                <li>\n'
            f'                    <a href="{esc(url)}"{target}>{label}</a>{desc_html}\n'
            f'                </li>'
        )
    if not rows:
        return ""
    return '            <ul class="clean-list">\n' + "\n".join(rows) + "\n            </ul>\n"

# --- Guide PDF + Prompt AI ---
pdf_cards = []
for pdf in data.get("guide_pdfs") if isinstance(data.get("guide_pdfs"), list) else []:
    if not isinstance(pdf, dict):
        continue
    filename = str(pdf.get("filename") or "").strip()
    if not filename:
        continue
    encoded = quote(filename)
    pdf_cards.append(
        f'                <a href="/pdf/{encoded}" target="_blank" rel="noopener" class="guide-box">\n'
        f'                    <div class="guide-icon">PDF</div>\n'
        f'                    <div class="guide-title">{esc(pdf.get("title") or filename)}</div>\n'
        f'                    <div class="guide-desc">{rich_text(pdf.get("description") or "")}</div>\n'
        f'                </a>'
    )

prompt_cards = []
for p in data.get("ai_prompts") if isinstance(data.get("ai_prompts"), list) else []:
    if isinstance(p, dict):
        p_title = p.get("title") or "Prompt"
        p_desc = str(p.get("description") or "").strip()
        p_text = str(p.get("prompt") or "")
    else:
        p_title, p_desc, p_text = "Prompt", "", str(p or "")
    desc_html = f'\n                    <p class="prompt-desc">{rich_text(p_desc)}</p>' if p_desc else ""
    prompt_cards.append(
        f'                <div class="prompt-item">\n'
        f'                    <div class="prompt-header">\n'
        f'                        <h3>{esc(p_title)}</h3>\n'
        f'                        <button type="button" class="copy-btn" onclick="copyPrompt(this)">Copia prompt</button>\n'
        f'                    </div>{desc_html}\n'
        f'                    <div class="prompt-box"><code>{esc(p_text)}</code></div>\n'
        f'                </div>'
    )

manifesto_parts = []
if pdf_cards:
    manifesto_parts.append(
        '            <p class="guide-intro">Archivio PDF — Guide storiche obsolete e non più supportate</p>\n'
        '            <div class="guide-grid">\n' + "\n".join(pdf_cards) + "\n            </div>\n"
    )
if prompt_cards:
    manifesto_parts.append(
        '            <p class="prompt-intro">Prompt pronti da copiare sulla vostra AI di fiducia</p>\n'
        '            <div class="prompt-grid">\n' + "\n".join(prompt_cards) + "\n            </div>\n"
    )
manifesto_section = render_section("manifesto", "".join(manifesto_parts))

# --- Produzioni & Link consigliati ---
productions_section = render_section("productions", render_clean_list(data.get("productions")))
recommended_section = render_section("recommended", render_clean_list(data.get("recommended_links")))

# --- Divagazioni ---
div_cards = []
for proj in data.get("divagazioni") if isinstance(data.get("divagazioni"), list) else []:
    if not isinstance(proj, dict) or not proj.get("visible", True):
        continue
    folder_raw = str(proj.get("folder") or "").strip("/")
    if not folder_raw:
        continue
    folder = quote(folder_raw)
    div_cards.append(
        f'                <a href="/progetti/{folder}/" class="guide-box">\n'
        f'                    <div class="guide-icon">▶</div>\n'
        f'                    <div class="guide-title">{esc(proj.get("title") or folder_raw)}</div>\n'
        f'                    <div class="guide-desc">{rich_text(proj.get("description") or "")}</div>\n'
        f'                </a>'
    )
divagazioni_body = (
    '            <p class="guide-intro">Pagine interattive e strumenti pratici che ho creato per divertimento o utilità:</p>\n'
    '            <div class="guide-grid">\n' + "\n".join(div_cards) + "\n            </div>\n"
    if div_cards else ""
)
divagazioni_section = render_section("divagazioni", divagazioni_body)

# --- Social ---
social_rows = []
for s in data.get("social") if isinstance(data.get("social"), list) else []:
    if not isinstance(s, dict) or not s.get("visible", True):
        continue
    url = str(s.get("url") or "").strip()
    if not url:
        continue
    social_rows.append(
        f'                <li><a href="{esc(url)}" target="_blank" rel="noopener">{esc(s.get("label") or s.get("id") or "Social")}</a></li>'
    )
social_section = render_section(
    "social",
    '            <ul class="social-list">\n' + "\n".join(social_rows) + "\n            </ul>\n" if social_rows else ""
)

# --- Eventi ---
future_events, past_events = [], []
for ev in data.get("events") if isinstance(data.get("events"), list) else []:
    if not isinstance(ev, dict):
        continue
    date_str = str(ev.get("date") or "").strip()
    try:
        ev_date = datetime.strptime(date_str, "%Y-%m-%d").date()
        is_past = ev_date < today
    except ValueError:
        is_past = ev.get("type") == "past"
    cls = "event past" if is_past else "event future"
    ev_title = rich_text(ev.get("title") or "")
    ev_desc = rich_text(ev.get("description") or "")
    row = (
        f'                <div class="{cls}">\n'
        f'                    <div class="event-date">{esc(date_str)}</div>\n'
        f'                    <div class="event-body"><strong>{ev_title}</strong><br>{ev_desc}</div>\n'
        f'                </div>'
    )
    (past_events if is_past else future_events).append(row)

events_body = (
    '            <div class="events-group-title">PROSSIMAMENTE</div>\n'
    + ("\n".join(future_events) + "\n" if future_events else '            <p>Nessun evento programmato al momento.</p>\n')
    + '            <div class="events-group-title">ARCHIVIO</div>\n'
    + ("\n".join(past_events) + "\n" if past_events else '            <p>Nessun evento passato.</p>\n')
)
events_section = render_section("events", events_body)

# --- Supporto + Modali QR ---
support_section = ""
qrcode_modals = []
s_cfg = section_cfg("support")
if s_cfg.get("visible", True):
    s_title = rich_text(s_cfg.get("title") or "Se vuoi supportarmi")
    s_desc = str(s_cfg.get("description") or "").strip()
    s_desc_html = f'\n            <p class="section-desc">{rich_text(s_desc)}</p>' if s_desc else ""
    support_boxes = []

    for item in data.get("support") if isinstance(data.get("support"), list) else []:
        if not isinstance(item, dict) or not item.get("visible", True):
            continue
        item_id_raw = str(item.get("id") or "")
        item_id = esc(item_id_raw)
        label = esc(item.get("label") or item_id_raw)
        desc = rich_text(item.get("description") or "")
        logo_html = f'<div class="support-logo">{item["logo_svg"]}</div>' if item.get("logo_svg") else ""
        item_type = item.get("type") or "link"

        if item_type == "qrcode":
            qr_src = esc(item.get("qrcode_image") or f"/{item_id_raw}-qr.png")
            box_content = (
                f'                    <div class="support-box-inner" data-modal="{item_id}" role="button" tabindex="0">\n'
                f'                        {logo_html}\n'
                f'                        <p class="support-desc">{desc}</p>\n'
                f'                        <span class="support-hint">Vedi QR code →</span>\n'
                f'                    </div>'
            )
            qrcode_modals.append(
                f'        <div id="modal-{item_id}" class="qrcode-modal" onclick="closeModal(\'{item_id}\')">\n'
                f'            <div class="modal-content" onclick="event.stopPropagation()">\n'
                f'                <button type="button" class="modal-close" onclick="closeModal(\'{item_id}\')" aria-label="Chiudi">✕</button>\n'
                f'                <h3>{label}</h3>\n'
                f'                <img src="{qr_src}" alt="QR Code {label}" class="modal-qr-image">\n'
                f'                <p class="modal-instructions">Scansiona con l\'app {label} per supportare il progetto.</p>\n'
                f'                <p class="modal-mobile-hint">Sei su smartphone? Fai uno screenshot, poi apri l\'app → Scansiona → Album → seleziona l\'immagine.</p>\n'
                f'            </div>\n'
                f'        </div>'
            )
        elif item_type == "iframe" and item_id_raw in embeds:
            box_content = f'                    <div class="support-iframe">{embeds[item_id_raw]}</div>'
        else:
            url = esc(item.get("url") or "#")
            box_content = (
                f'                    <a href="{url}" target="_blank" rel="noopener" class="support-box-inner">\n'
                f'                        {logo_html}\n'
                f'                        <p class="support-desc">{desc}</p>\n'
                f'                    </a>'
            )

        support_boxes.append(
            f'                <div class="support-box">\n'
            f'                    <h3>{label}</h3>\n'
            f'{box_content}\n'
            f'                </div>'
        )

    if support_boxes:
        support_section = (
            f'        <section class="support" id="support">\n'
            f'            <h2>{s_title}</h2>{s_desc_html}\n'
            f'            <div class="support-grid">\n' + "\n".join(support_boxes) + "\n            </div>\n"
            f'        </section>'
        )

# --- Cookies ---
cookies_paras = "\n".join(
    f"            <p>{rich_text(p.strip())}</p>"
    for p in str(data.get("cookies_text") or "").splitlines()
    if p.strip()
)
cookies_section = render_section("cookies", cookies_paras + "\n" if cookies_paras else "")

# --- Navigazione ---
nav_order = ["manifesto", "productions", "divagazioni", "social", "events", "recommended", "support", "cookies"]
nav_items = [
    f'                <li><a href="#{key}">{esc(section_cfg(key).get("title") or key.capitalize())}</a></li>'
    for key in nav_order
    if section_cfg(key).get("visible", True)
]
nav_html = '        <nav class="site-nav" aria-label="Menu principale">\n            <ul>\n' + "\n".join(nav_items) + "\n            </ul>\n        </nav>"

og_version = int(time.time())
title_site = esc(site.get("title") or "Stefano Droghetti")
tagline_site = esc(site.get("tagline") or "")
bio_site = rich_text(site.get("bio_placeholder") or "")
footer_site = rich_text(site.get("footer") or "")

sections_block = "\n".join(
    block for block in [
        manifesto_section,
        productions_section,
        divagazioni_section,
        social_section,
        events_section,
        recommended_section,
        support_section,
        cookies_section,
    ] if block
)

modals_block = ("\n".join(qrcode_modals) + "\n") if qrcode_modals else ""

html_out = f"""<!DOCTYPE html>
<html lang="it">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>{title_site} - Sito Ufficiale</title>
    <meta name="description" content="{tagline_site}">
    <link rel="icon" type="image/png" href="/favicon.png">
    <meta property="og:type" content="website">
    <meta property="og:url" content="https://stefanodroghetti.it/">
    <meta property="og:title" content="{title_site}">
    <meta property="og:description" content="{tagline_site}">
    <meta property="og:image" content="https://stefanodroghetti.it/og-image.jpg?v={og_version}">
    <link rel="canonical" href="https://stefanodroghetti.it/">
    <link rel="stylesheet" href="/style.css">
</head>
<body>
    <main>
        <header class="site-header">
            <div class="header-band">
                <h1>{title_site}</h1>
                <div class="header-arrow" aria-hidden="true"></div>
            </div>
            <div class="header-rule" aria-hidden="true"></div>
            <p class="tagline">{tagline_site}</p>
        </header>

        <section class="bio">
            <p>{bio_site}</p>
            <div class="bio-meta">
                <span>Oggi ho {age} anni.</span>
                <a href="https://github.com/stefanodroghetti/stefanodroghetti-site/commits/main/" target="_blank" rel="noopener">Vedi come si evolve questo sito →</a>
            </div>
        </section>

{sections_block}

        <footer>
            <p>{footer_site}</p>
        </footer>
    </main>

{modals_block}    <button type="button" id="back-to-top" class="back-to-top" aria-label="Torna in cima" title="Torna in cima"></button>
{nav_html}

    <script>
        async function copyPrompt(btn) {{
            const code = btn.closest(".prompt-item")?.querySelector("code");
            if (!code) return;
            const orig = btn.textContent;
            try {{
                await navigator.clipboard.writeText(code.innerText.trim());
                btn.textContent = "Copiato!";
                btn.classList.add("copied");
                setTimeout(() => {{
                    btn.textContent = orig;
                    btn.classList.remove("copied");
                }}, 2000);
            }} catch {{
                btn.textContent = "Seleziona a mano";
            }}
        }}

        const navLinks = document.querySelectorAll(".site-nav a");
        const sections = document.querySelectorAll("section[id]");
        window.addEventListener("scroll", () => {{
            let current = "";
            sections.forEach(section => {{
                if (window.scrollY >= (section.offsetTop - 250)) {{
                    current = section.getAttribute("id");
                }}
            }});
            navLinks.forEach(link => {{
                link.classList.toggle("active", link.getAttribute("href") === "#" + current);
            }});
        }});

        function adjustBodyPadding() {{
            const nav = document.querySelector(".site-nav");
            if (nav) {{
                document.body.style.paddingBottom = (nav.offsetHeight + 40) + "px";
                document.documentElement.style.setProperty("--nav-h", nav.offsetHeight + "px");
            }}
        }}
        window.addEventListener("resize", adjustBodyPadding);
        window.addEventListener("load", adjustBodyPadding);
        adjustBodyPadding();

        function openModal(id) {{
            const m = document.getElementById("modal-" + id);
            if (m) {{
                m.classList.add("active");
                document.body.style.overflow = "hidden";
            }}
        }}
        function closeModal(id) {{
            const m = document.getElementById("modal-" + id);
            if (m) {{
                m.classList.remove("active");
                document.body.style.overflow = "";
            }}
        }}
        document.addEventListener("DOMContentLoaded", () => {{
            document.querySelectorAll(".support-box-inner[data-modal]").forEach(el => {{
                el.addEventListener("click", () => openModal(el.dataset.modal));
                el.addEventListener("keydown", e => {{
                    if (e.key === "Enter" || e.key === " ") {{
                        e.preventDefault();
                        openModal(el.dataset.modal);
                    }}
                }});
            }});
            document.addEventListener("keydown", e => {{
                if (e.key === "Escape") {{
                    document.querySelectorAll(".qrcode-modal.active").forEach(m => m.classList.remove("active"));
                    document.body.style.overflow = "";
                }}
            }});
        }});

        const backToTop = document.getElementById("back-to-top");
        if (backToTop) {{
            backToTop.addEventListener("click", () => window.scrollTo({{ top: 0, behavior: "smooth" }}));
            window.addEventListener("scroll", () => {{
                backToTop.classList.toggle("visible", window.scrollY > 600);
            }});
        }}
    </script>
</body>
</html>
"""

tmp_index = "index.html.tmp"
with open(tmp_index, "w", encoding="utf-8") as f:
    f.write(html_out)
os.replace(tmp_index, "index.html")

print("✅ index.html generato con successo!")
PYTHON_SCRIPT

echo "🎉 Build completata!"
