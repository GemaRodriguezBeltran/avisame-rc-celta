const fs = require('fs');
const path = require('path');

const SCRIPT_DIR = __dirname;
const ENV_FILE = path.join(SCRIPT_DIR, '.env');
const HTML_FILE = path.join(SCRIPT_DIR, 'landing.html');

const SESSION_ID = process.argv[2] || '240895';

if (typeof fetch === 'undefined') {
    console.error('ERROR: this script requires Node 18+ (the global fetch API is missing on your version).');
    console.error('Check your Node version with: node --version');
    process.exit(1);
}

function loadEnv(filepath) {
    if (!fs.existsSync(filepath)) {
        console.error(`ERROR: .env not found at ${filepath}`);
        process.exit(1);
    }
    const env = {};
    const content = fs.readFileSync(filepath, 'utf8');
    for (const line of content.split(/\r?\n/)) {
        const m = line.match(/^\s*([A-Z_][A-Z0-9_]*)\s*=\s*(.*?)\s*$/);
        if (m) env[m[1]] = m[2];
    }
    return env;
}

function escapeHtml(s) {
    return String(s)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function getLocalized(obj, prefer = ['es-ES', 'en-US', 'ca-ES']) {
    if (!obj || typeof obj !== 'object') return null;
    for (const key of prefer) {
        if (obj[key]) return obj[key];
    }
    for (const key of Object.keys(obj)) {
        if (obj[key]) return obj[key];
    }
    return null;
}

const MONTHS_ES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

function formatDate(iso) {
    if (!iso) return '';
    const d = new Date(iso);
    if (isNaN(d.getTime())) return iso;
    const day = String(d.getDate()).padStart(2, '0');
    const month = MONTHS_ES[d.getMonth()];
    const year = d.getFullYear();
    const hour = String(d.getHours()).padStart(2, '0');
    const minute = String(d.getMinutes()).padStart(2, '0');
    return `${day} ${month} ${year}, ${hour}:${minute}`;
}

const numFmt = new Intl.NumberFormat('es-ES');

function formatPrice(min, max) {
    if (min == null || max == null) return '—';
    if (min === max) return `${min} €`;
    return `${min} € – ${max} €`;
}

function computeAvailability(session) {
    let total = 0, available = 0;
    const pts = session && session.availability && session.availability.price_types;
    if (Array.isArray(pts)) {
        for (const pt of pts) {
            const a = pt && pt.availability;
            if (a) {
                if (typeof a.total === 'number') total += a.total;
                if (typeof a.available === 'number') available += a.available;
            }
        }
    }
    const pct = total > 0 ? Math.round((available / total) * 100) : 0;
    return { total, available, pct };
}

function computeEventDisplay(session) {
    const title = session.event && session.event.name ? session.event.name : (session.name || '');
    const subtitle = getLocalized(session.event && session.event.texts && session.event.texts.subtitle) || '';
    const venue = (session.venue && session.venue.name) || '';
    const city = (session.venue && session.venue.location && session.venue.location.city) || '';
    const venueStr = [venue, city].filter(Boolean).join(', ');
    const dateStr = formatDate(session.date && session.date.start);
    const priceMin = session.price && session.price.min && session.price.min.value;
    const priceMax = session.price && session.price.max && session.price.max.value;
    const priceStr = formatPrice(priceMin, priceMax);

    const { total, available, pct } = computeAvailability(session);
    const availStr = total > 0
        ? `${numFmt.format(available)} / ${numFmt.format(total)} (${pct}%)`
        : '—';

    let status = 'ON SALE';
    let statusClass = '';
    if (session.sold_out) {
        status = 'AGOTADAS';
        statusClass = ' event-status-soldout';
    } else if (!session.on_sale || !session.for_sale) {
        status = 'NO DISPONIBLE';
        statusClass = ' event-status-soldout';
    }

    return {
        sessionId: session.id != null ? String(session.id) : '',
        title, subtitle, venueStr, dateStr, priceStr, availStr, status, statusClass
    };
}

async function getAccessToken(baseUrl, env) {
    const body = new URLSearchParams({
        grant_type: 'client_credentials',
        channel_id: env.ONEBOX_CHANNEL_ID,
        client_id: env.ONEBOX_CLIENT_ID,
        client_secret: env.ONEBOX_CLIENT_SECRET
    });
    const resp = await fetch(`${baseUrl}/oauth/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body
    });
    if (!resp.ok) {
        const txt = await resp.text();
        throw new Error(`token request failed: HTTP ${resp.status}\n${txt}`);
    }
    const json = await resp.json();
    if (!json.access_token) throw new Error('token response had no access_token field');
    return json.access_token;
}

async function getSession(baseUrl, token, sessionId) {
    const resp = await fetch(`${baseUrl}/catalog-api/v1/sessions`, {
        headers: { Authorization: `Bearer ${token}` }
    });
    if (!resp.ok) {
        const txt = await resp.text();
        throw new Error(`sessions request failed: HTTP ${resp.status}\n${txt}`);
    }
    const data = await resp.json();
    const list = Array.isArray(data.data) ? data.data : [];
    const session = list.find(s => String(s.id) === String(sessionId));
    if (!session) throw new Error(`session ${sessionId} not found in /sessions response`);
    return session;
}

async function getSectors(baseUrl, token, sessionId) {
    const url = `${baseUrl}/catalog-api/v1/sessions/${sessionId}/availability`;
    const resp = await fetch(url, { headers: { Authorization: `Bearer ${token}` } });
    if (!resp.ok) {
        const txt = await resp.text();
        throw new Error(`availability request failed: HTTP ${resp.status}\n${txt}`);
    }
    const data = await resp.json();
    if (!Array.isArray(data.sectors)) throw new Error('availability response had no sectors[] array');
    return data.sectors
        .filter(s => s && s.id != null && s.name != null)
        .map(s => ({ id: s.id, name: String(s.name) }));
}

const ICON_CALENDAR = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="4" width="18" height="18" rx="2" ry="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/></svg>';
const ICON_PIN      = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 10c0 7-9 13-9 13s-9-6-9-13a9 9 0 0 1 18 0z"/><circle cx="12" cy="10" r="3"/></svg>';
const ICON_DOLLAR   = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="12" y1="1" x2="12" y2="23"/><path d="M17 5H9.5a3.5 3.5 0 0 0 0 7h5a3.5 3.5 0 0 1 0 7H6"/></svg>';

function buildEventCard(d) {
    const subtitleHtml = d.subtitle
        ? `\n                        <p class="event-subtitle">${escapeHtml(d.subtitle)}</p>`
        : '';

    return [
        '<section class="event-card" id="event-card">',
        '            <div class="event-card-inner">',
        '                <div class="event-card-header">',
        '                    <div>',
        `                        <h2 class="event-title">${escapeHtml(d.title)}</h2>${subtitleHtml}`,
        '                    </div>',
        `                    <span class="event-status${d.statusClass}">${escapeHtml(d.status)}</span>`,
        '                </div>',
        '                <div class="event-meta">',
        '                    <span class="event-meta-item">',
        `                        ${ICON_CALENDAR}`,
        `                        ${escapeHtml(d.dateStr)}`,
        '                    </span>',
        '                    <span class="event-meta-item">',
        `                        ${ICON_PIN}`,
        `                        ${escapeHtml(d.venueStr)}`,
        '                    </span>',
        '                    <span class="event-meta-item">',
        `                        ${ICON_DOLLAR}`,
        `                        ${escapeHtml(d.priceStr)}`,
        '                    </span>',
        '                </div>',
        '            </div>',
        '            <div class="event-availability">',
        '                <span class="availability-label">Disponibilidad</span>',
        `                <span class="availability-value">${escapeHtml(d.availStr)}</span>`,
        '            </div>',
        '        </section>'
    ].join('\n');
}

function buildHiddenFields(d) {
    const indent = '                    ';
    const lines = [
        '<div id="event-hidden-fields">',
        `${indent}<input type="hidden" name="SESSION" value="${escapeHtml(d.sessionId)}">`,
        `${indent}<input type="hidden" name="EVENT" value="${escapeHtml(d.title)}">`,
        `${indent}<input type="hidden" name="SUBTITLE" value="${escapeHtml(d.subtitle)}">`,
        `${indent}<input type="hidden" name="EVT_DATE" value="${escapeHtml(d.dateStr)}">`,
        `${indent}<input type="hidden" name="VENUE" value="${escapeHtml(d.venueStr)}">`,
        `${indent}<input type="hidden" name="PRICE" value="${escapeHtml(d.priceStr)}">`,
        `${indent}<input type="hidden" name="AVAIL" value="${escapeHtml(d.availStr)}">`,
        `${indent}<input type="hidden" name="STATUS" value="${escapeHtml(d.status)}">`,
        '                </div>'
    ];
    return lines.join('\n');
}

async function getMailchimpFormConfig(dc, apiKey, audienceId) {
    const auth = 'Basic ' + Buffer.from('anystring:' + apiKey).toString('base64');

    const accountResp = await fetch(`https://${dc}.api.mailchimp.com/3.0/`, {
        headers: { Authorization: auth }
    });
    if (!accountResp.ok) {
        const txt = await accountResp.text();
        throw new Error(`Mailchimp /3.0/ failed: HTTP ${accountResp.status}\n${txt}`);
    }
    const account = await accountResp.json();
    if (!account.account_id) throw new Error('Mailchimp /3.0/ response had no account_id');

    const listResp = await fetch(`https://${dc}.api.mailchimp.com/3.0/lists/${audienceId}`, {
        headers: { Authorization: auth }
    });
    if (!listResp.ok) {
        const txt = await listResp.text();
        throw new Error(`Mailchimp /lists/${audienceId} failed: HTTP ${listResp.status}\n${txt}`);
    }
    const list = await listResp.json();
    const subUrl = list.subscribe_url_long || '';
    let formActionHost = '';
    try { formActionHost = new URL(subUrl).host; } catch (_) {}
    if (!formActionHost) throw new Error(`could not parse subscribe_url_long: ${subUrl}`);

    return { userId: account.account_id, formActionHost };
}

function buildMailchimpConfig(userId, audienceId, formActionHost) {
    const json = JSON.stringify({
        formActionHost: formActionHost || '',
        userId: userId || '',
        audienceId: audienceId || ''
    });
    return [
        '<script id="mailchimp-config">',
        `        window.MAILCHIMP_CONFIG = ${json};`,
        '    </script>'
    ].join('\n');
}

function rebuildSelect(sectors) {
    const optionIndent = '                        ';
    const closeIndent = '                    ';
    const lines = [
        '<select id="grada" name="grada" required>',
        `${optionIndent}<option value="" disabled selected>Selecciona una grada</option>`,
        ...sectors.map(s =>
            `${optionIndent}<option value="${escapeHtml(s.id)}">${escapeHtml(s.name)}</option>`
        ),
        `${closeIndent}</select>`
    ];
    return lines.join('\n');
}

async function main() {
    const env = loadEnv(ENV_FILE);
    const required = ['ONEBOX_BASE_URL', 'ONEBOX_CLIENT_ID', 'ONEBOX_CLIENT_SECRET', 'ONEBOX_CHANNEL_ID'];
    const missing = required.filter(k => !env[k]);
    if (missing.length) {
        console.error(`ERROR: missing env vars: ${missing.join(', ')}`);
        process.exit(1);
    }

    const baseUrl = env.ONEBOX_BASE_URL.replace(/\/+$/, '');

    const token = await getAccessToken(baseUrl, env);
    const session = await getSession(baseUrl, token, SESSION_ID);
    const sectors = await getSectors(baseUrl, token, SESSION_ID);

    if (sectors.length === 0) {
        console.error(`ERROR: zero sectors returned for session ${SESSION_ID}`);
        process.exit(1);
    }

    if (!fs.existsSync(HTML_FILE)) {
        console.error(`ERROR: landing.html not found at ${HTML_FILE}`);
        process.exit(1);
    }

    let html = fs.readFileSync(HTML_FILE, 'utf8');
    const display = computeEventDisplay(session);

    const eventCardRe = /<section[^>]*id="event-card"[^>]*>[\s\S]*?<\/section>/;
    if (!eventCardRe.test(html)) {
        console.error('ERROR: could not find <section id="event-card"> in landing.html');
        process.exit(1);
    }
    html = html.replace(eventCardRe, buildEventCard(display));

    const hiddenRe = /<div\s+id="event-hidden-fields"[^>]*>[\s\S]*?<\/div>/;
    if (!hiddenRe.test(html)) {
        console.error('ERROR: could not find <div id="event-hidden-fields"> in landing.html');
        process.exit(1);
    }
    html = html.replace(hiddenRe, buildHiddenFields(display));

    const selectRe = /<select\s+id="grada"[^>]*>[\s\S]*?<\/select>/;
    if (!selectRe.test(html)) {
        console.error('ERROR: could not find <select id="grada"> in landing.html');
        process.exit(1);
    }
    html = html.replace(selectRe, rebuildSelect(sectors));

    let mcUserId = '', mcAudience = '', mcHost = '';
    if (env.MAILCHIMP_API_KEY && env.MAILCHIMP_AUDIENCE_ID) {
        const dc = env.MAILCHIMP_API_KEY.split('-').pop();
        mcAudience = env.MAILCHIMP_AUDIENCE_ID;
        const c = await getMailchimpFormConfig(dc, env.MAILCHIMP_API_KEY, mcAudience);
        mcUserId = c.userId;
        mcHost = c.formActionHost;
    }

    const mailchimpRe = /<script\s+id="mailchimp-config"[^>]*>[\s\S]*?<\/script>/;
    if (!mailchimpRe.test(html)) {
        console.error('ERROR: could not find <script id="mailchimp-config"> in landing.html');
        process.exit(1);
    }
    html = html.replace(mailchimpRe, buildMailchimpConfig(mcUserId, mcAudience, mcHost));

    fs.writeFileSync(HTML_FILE, html, 'utf8');

    console.log(`OK: baked event card + hidden fields + ${sectors.length} sectors into landing.html (session ${SESSION_ID}).`);
    if (mcHost) {
        console.log(`Mailchimp config baked (host=${mcHost}, audience=${mcAudience}, userId=${mcUserId}).`);
    } else {
        console.log('NOTE: MAILCHIMP_API_KEY / MAILCHIMP_AUDIENCE_ID not set in .env; Mailchimp config left empty.');
    }
}

main().catch(err => {
    console.error('ERROR:', err.message);
    process.exit(1);
});
