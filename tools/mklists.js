// Reads the website's lists (communities, cities, provinces, quiz...) from live/app.js and writes them
// as ios/OhSnapp/Resources/lists.json, so the iPhone app, the Android app and the site always match.
// Run after the site's lists change:   node ios/tools/mklists.js
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..');
const src = fs.readFileSync(process.argv[2] || path.join(ROOT, 'live', 'app.js'), 'utf8');
const names = ['COMM','LOOK','GENDERS','INTENTS','PROMPTS','REASONS','PROVINCES','US_STATES','HOME_COUNTRIES','OTHER_COUNTRIES','US_CITIES','CITIES','KM','REQUEST_KINDS','EDUCATION','LANGS','INTERESTS','HAS_KIDS','WANTS_KIDS','DRINKING','SMOKING','HEARD','SAFETY_WORDS','EXIT_REASONS','QUIZ','ETHNICITY','LANGS_MORE'];
global.COUNTRY_CODE = {'Canada': 'CA', 'United States': 'US'}; // filled while OTHER_COUNTRIES is read (same as the site)
const ctx = {};
for (const n of names) {
  const m = src.match(new RegExp('^const ' + n + ' = ', 'm'));
  if (!m) throw new Error('missing ' + n);
  let i = m.index + m[0].length, depth = 0, j = i, inStr = null;
  for (; j < src.length; j++) {
    const c = src[j];
    if (inStr) { if (c === '\\') { j++; continue; } if (c === inStr) inStr = null; continue; }
    if (c === "'" || c === '"' || c === '`') { inStr = c; continue; }
    if ('([{'.includes(c)) depth++;
    if (')]}'.includes(c)) depth--;
    if (c === ';' && depth === 0) break;
  }
  ctx[n] = eval('(' + src.slice(i, j) + ')');
}
// Maps are written as [key, label] pairs so their order is kept.
const pairs = (o, f = v => v) => Object.entries(o).map(([k, v]) => [k, String(f(v))]);
const city = c => ({ name: c[0], region: c[1], lat: Number(Number(c[2]).toFixed(2)), lng: Number(Number(c[3]).toFixed(2)) });
const out = {
  community: pairs(ctx.COMM, v => v.long), communityShort: pairs(ctx.COMM, v => v.label),
  communitySet: Object.entries(ctx.COMM).map(([k, v]) => [k, v.set]),
  look: pairs(ctx.LOOK), genders: pairs(ctx.GENDERS), intents: pairs(ctx.INTENTS), prompts: ctx.PROMPTS,
  reasons: pairs(ctx.REASONS), provinces: pairs(ctx.PROVINCES), usStates: pairs(ctx.US_STATES),
  homeCountries: ctx.HOME_COUNTRIES, otherCountries: ctx.OTHER_COUNTRIES,
  cities: ctx.CITIES.map(city), usCities: ctx.US_CITIES.map(city),
  km: ctx.KM.map(([v, t]) => [v === '' ? null : Number(v), t]),
  requestKinds: pairs(ctx.REQUEST_KINDS), education: pairs(ctx.EDUCATION), langs: pairs(ctx.LANGS), interests: pairs(ctx.INTERESTS),
  hasKids: pairs(ctx.HAS_KIDS), wantsKids: pairs(ctx.WANTS_KIDS), drinking: pairs(ctx.DRINKING), smoking: pairs(ctx.SMOKING),
  heard: pairs(ctx.HEARD), exitReasons: pairs(ctx.EXIT_REASONS),
  quiz: ctx.QUIZ.map(([q, o]) => ({ q, options: o })),
  safetyWords: ctx.SAFETY_WORDS,
  ethnicity: pairs(ctx.ETHNICITY), countryCode: global.COUNTRY_CODE, langsMore: pairs(ctx.LANGS_MORE),
};
const file = path.join(ROOT, 'ios', 'OhSnapp', 'Resources', 'lists.json');
fs.writeFileSync(file, JSON.stringify(out));
console.log('lists.json: cities', out.cities.length, out.usCities.length, 'countries', out.otherCountries.length, 'codes', Object.keys(out.countryCode).length, 'quiz', out.quiz.length);
