# Oh Snapp for iPhone and iPad

The native iOS app (SwiftUI) of [Oh Snapp](https://ohsnapp.ca), the app where redheads and Black singles meet.
Developed by [zGenMedia](https://zgenmedia.com).

- `project.yml`: the Xcode project, generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`xcodegen generate`).
- `OhSnapp/Sources`: the app. `OhSnapp/Resources`: fonts, pictures, lists and French text (`fr.json`).
- `node tools/checkfr.js`: checks that every text the app shows has French.
- Every push is built on a Mac by GitHub Actions; results and simulator screenshots go to the `ios-build` branch.

The app talks to Oh Snapp's server with its public (publishable) key only. No passwords, signing keys or private keys are kept here.
