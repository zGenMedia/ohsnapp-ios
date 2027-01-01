// Checks that every text the iPhone app shows has French: plain texts must be in Resources/fr.json,
// texts with a name or number must match one of the patterns in Fr.swift.   node ios/tools/checkfr.js
const fs = require('fs'), path = require('path');
const DIR = path.join(__dirname, '..', 'OhSnapp', 'Sources');
const FR = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'OhSnapp', 'Resources', 'fr.json'), 'utf8'));
const frSwift = fs.readFileSync(path.join(DIR, 'Fr.swift'), 'utf8');
const pats = [...frSwift.matchAll(/\(#"((?:[^"]|"(?!#))*)"#,/g)].map(m => new RegExp('^(?:' + m[1] + ')$'));
// Strings the user never sees, or that are not words (code, keys, logs, formats, fonts, symbols).
const SKIP = /^(iPhone|iPad|Android|CrOS|Chromebook|Windows|Mac|Linux|Edge|Opera|Firefox|Chrome|Safari|SamsungBrowser|Safari\/|OPR\/\|Opera|Chrome\/|CFNetwork\|supabase-swift|Macintosh\|Mac OS X|FBAN\|FBAV\|FB_IAB|EdgA\?\/\|EdgiOS|FxiOS\|Firefox\/|CriOS\|Chrome\/|DAILY_LIKES_USED|EEE.*|MMM|LIKE|PASS|SAVE|English|Français|OhSnapp iOS.*|OhSnapp\.ca ·|lang|Lady Marmalade, Queen St E|my city|Welcome to Oh Snapp7!|[a-z]+[A-Z][A-Za-z]*|y{4}-.*)$|not loaded$|not recorded$|^CI[A-Z]|^input|^NS|^UI|^GAD|Oh Snapp invite$|^iPhone app \(|^notifications not available$/;
const miss = [];
// Reads Swift string literals (with nested \( ... ) that may hold their own strings) and renders each
// twice: once taking the first quoted choice inside every \( ... ), once the last. Other \( ... ) become "7".
function literals(line) {
  const out = []; let i = 0;
  const readStr = () => {
    i++; let A = '', B = '';
    while (i < line.length && line[i] !== '"') {
      if (line[i] === '\\' && line[i + 1] === '(') {
        i += 2; let depth = 1; const inner = []; const start = i;
        while (i < line.length && depth) {
          if (line[i] === '"') { inner.push(readStr()); continue; }
          if (line[i] === '(') depth++; else if (line[i] === ')') depth--;
          i++;
        }
        // Only a choice (a ? "x" : "y") shows its own words; anything else (a ?? "", joined(", ")) is a value.
        const code = line.slice(start, i - 1);
        if (inner.length && / \? /.test(code) && / : /.test(code)) { A += inner[0][0]; B += inner[inner.length - 1][1]; } else { A += '7'; B += '7'; }
        continue;
      }
      if (line[i] === '\\') { A += line.slice(i, i + 2); B += line.slice(i, i + 2); i += 2; continue; }
      A += line[i]; B += line[i]; i++;
    }
    i++; return [A, B];
  };
  while (i < line.length) {
    if (line[i] === '/' && line[i + 1] === '/') break;
    if (line[i] === '#' && line[i + 1] === '"') { const e = line.indexOf('"#', i + 2); i = e < 0 ? line.length : e + 2; continue; }
    if (line[i] === '"') { const raw0 = i; const v = readStr(); out.push({ raw: line.slice(raw0, i), v }); continue; }
    i++;
  }
  return out;
}
const has0 = t => FR[t] !== undefined || pats.some(r => r.test(t));
const has = t => [t, t.replace(/^([✕♥]) /, '$1  '), t.replace(/\b7\b/g, '5m'), t.replace(/\b7\b/g, 'Sam'), t.replace(/\b7\b/g, 'Dec 9')].some(has0);
// Pieces the code joins to an already translated text.
const JOINED = /^(· VIP|Edit my 7|a word|Your 7 has 7 that some people find hurtful or too forward: 7|7: 7 7|7: 7 (on|off)|7 · 7 · 7|7 · 7|7, 7|, 7)$/;
for (const f of fs.readdirSync(DIR).filter(f => f.endsWith('.swift') && !/^(Lists|Api|Models|Fr|Config)\.swift$/.test(f))) {
  fs.readFileSync(path.join(DIR, f), 'utf8').split('\n').forEach((line, i) => {
    if (/^\s*(import|\/\/|\/\*|\*)/.test(line) || /systemName:|\.custom\(|forKey|Prefs\.|logError|accessibilityIdentifier|NSRegularExpression|dateFormat|identifier:|forResource|\.json|Notification|crash:/.test(line)) return;
    for (const { raw, v } of literals(line)) {
      if (SKIP.test(raw.slice(1, -1)) || /https?:|mailto:|\.(swift|json|jpg|png|ttf)|#[a-z]+"$/.test(raw)) continue;
      for (const s0 of new Set(v)) {
        const t = s0.replace(/\\"/g, '"').replace(/\\n/g, ' ').replace(/\s+/g, ' ').trim();
        if (!/[A-Za-z]{3}/.test(t) || !/[ A-Z]/.test(t) || /^[a-z_]+$/.test(t) || SKIP.test(t)) continue;
        if (!t.includes(' ') && /[._\-|]/.test(t)) continue;
        const ok = JOINED.test(t) || has(t) || (t.includes(' · ') && t.split(' · ').every(p => has(p) || !/[A-Za-z]{3}/.test(p)));
        if (!ok) miss.push(`${f}:${i + 1}  ${t}`);
      }
    }
  });
}
console.log('iPhone texts without French:', miss.length); miss.forEach(m => console.log('  - ' + m.slice(0, 220)));
process.exit(miss.length ? 1 : 0);
