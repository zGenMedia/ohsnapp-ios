// Makes ios/OhSnapp/Resources/fr.json: the French text slots for the iPhone app.
// Same source as the Android app: the website's dictionary (app/i18n-fr.js) + android/tools/fr-android.json,
// plus ios/tools/fr-ios.json for the few sentences only the iPhone app uses.
// Run after changing any of them:   node ios/tools/mkfr.js
const fs = require('fs'), vm = require('vm'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..'), APP = process.env.SITE_APP || path.join(ROOT, 'app');
const ctx = { window: {}, document: { documentElement: { classList: { add() {} } }, head: { appendChild() {} }, createElement: () => ({}), readyState: 'loading', title: '', querySelectorAll: () => [], addEventListener() {} },
  localStorage: { getItem: () => null, setItem() {} }, sessionStorage: { getItem: () => null, setItem() {}, removeItem() {} }, addEventListener() {}, navigator: { language: 'fr' },
  location: { search: '', href: 'http://x/' }, URL, Set, Object, Intl, Date, Number, NodeFilter: {}, MutationObserver: function () { this.observe = () => {}; }, console };
vm.createContext(ctx);
vm.runInContext(fs.readFileSync(path.join(APP, 'i18n.js'), 'utf8'), ctx);
vm.runInContext(fs.readFileSync(path.join(APP, 'i18n-fr.js'), 'utf8'), ctx);
const out = {};
for (const [k, v] of Object.entries(ctx.window.I18N.FR)) if (typeof v === 'string' && !k.includes('{}')) out[k] = v;
Object.assign(out, JSON.parse(fs.readFileSync(path.join(ROOT, 'android', 'tools', 'fr-android.json'), 'utf8')));
Object.assign(out, JSON.parse(fs.readFileSync(path.join(__dirname, 'fr-ios.json'), 'utf8')));
const file = path.join(ROOT, 'ios', 'OhSnapp', 'Resources', 'fr.json');
fs.writeFileSync(file, JSON.stringify(out, Object.keys(out).sort(), 0));
console.log('fr.json:', Object.keys(out).length, 'texts');
