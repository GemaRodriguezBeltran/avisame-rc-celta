const fs = require('fs');
const path = require('path');

const SCRIPT_DIR = __dirname;
const ENV_FILE = path.join(SCRIPT_DIR, '.env');

if (typeof fetch === 'undefined') {
    console.error('ERROR: this script requires Node 18+ (the global fetch API is missing).');
    console.error('Check your Node version with: node --version');
    process.exit(1);
}

const SCHEMA = [
    { tag: 'FNAME',    name: 'Nombre' },
    { tag: 'LNAME',    name: 'Apellido' },
    { tag: 'GRADA_ID', name: 'Grada (ID)' },
    { tag: 'GRADA',    name: 'Grada' },
    { tag: 'CONSENT',  name: 'Consentimiento privacidad' },
    { tag: 'SESSION',  name: 'Sesion ID' },
    { tag: 'EVENT',    name: 'Evento' },
    { tag: 'SUBTITLE', name: 'Subtitulo' },
    { tag: 'EVT_DATE', name: 'Fecha del evento' },
    { tag: 'VENUE',    name: 'Estadio' },
    { tag: 'PRICE',    name: 'Precio' },
    { tag: 'AVAIL',    name: 'Disponibilidad' },
    { tag: 'STATUS',   name: 'Estado' }
];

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

async function main() {
    const env = loadEnv(ENV_FILE);
    const apiKey = env.MAILCHIMP_API_KEY;
    const audienceId = env.MAILCHIMP_AUDIENCE_ID;

    if (!apiKey || !audienceId) {
        console.error('ERROR: MAILCHIMP_API_KEY and MAILCHIMP_AUDIENCE_ID must be set in .env');
        process.exit(1);
    }

    const dc = apiKey.split('-')[1];
    if (!dc) {
        console.error('ERROR: API key must end with "-{dc}" (e.g. "abc...def-us6")');
        process.exit(1);
    }

    const baseUrl = `https://${dc}.api.mailchimp.com/3.0`;
    const auth = 'Basic ' + Buffer.from('anystring:' + apiKey).toString('base64');

    console.log(`Audience ${audienceId} on ${dc}`);
    console.log('');

    const listResp = await fetch(`${baseUrl}/lists/${audienceId}/merge-fields?count=100`, {
        headers: { Authorization: auth }
    });
    if (!listResp.ok) {
        const txt = await listResp.text();
        console.error(`ERROR: list merge-fields failed: HTTP ${listResp.status}\n${txt}`);
        process.exit(1);
    }
    const listJson = await listResp.json();
    const existingTags = new Set((listJson.merge_fields || []).map(f => String(f.tag).toUpperCase()));

    let created = 0;
    let existed = 0;

    for (const field of SCHEMA) {
        if (existingTags.has(field.tag)) {
            existed++;
            console.log(`= ${field.tag.padEnd(10)} already exists`);
            continue;
        }
        const createResp = await fetch(`${baseUrl}/lists/${audienceId}/merge-fields`, {
            method: 'POST',
            headers: { Authorization: auth, 'Content-Type': 'application/json' },
            body: JSON.stringify({ tag: field.tag, name: field.name, type: 'text' })
        });
        if (!createResp.ok) {
            const txt = await createResp.text();
            console.error(`ERROR creating ${field.tag}: HTTP ${createResp.status}\n${txt}`);
            process.exit(1);
        }
        created++;
        console.log(`+ ${field.tag.padEnd(10)} created  (${field.name})`);
    }

    console.log('');
    console.log(`Done. Created ${created}, already existed ${existed}, total ${SCHEMA.length} in schema.`);
}

main().catch(err => {
    console.error('ERROR:', err.message);
    process.exit(1);
});
