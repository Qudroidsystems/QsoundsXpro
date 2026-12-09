# QsoundsXpro

Music practice for drummers and other musicians, by **Qudroid Systems**:
stem separation, song looper, pattern sequencer, groove library and practice tools.

Runs on iPhone, iPad, Android phones and tablets, macOS and Windows. Works offline first; signing in adds
stem separation, sync across devices and the online groove library. The server is the **Qsounds** Laravel app.

## Run

```bash
cd ~/StudioProjects/QsoundsXpro
flutter pub get
flutter run -d macos          # or an iPhone, Android device, Windows
flutter test
```

A debug build talks to the Qsounds server in XAMPP (`http://localhost/Qsounds/public`, or `10.0.2.2` from the
Android emulator). Point it elsewhere with `--dart-define=QSOUNDS_API=https://…`.

## Layout

- `lib/core/`: config, settings (`Store`), the six looks (`Cockpit`), fonts, Ed25519 for licences
- `lib/controllers/account.dart`: sign-in that keeps working offline
- `lib/services/`: `CloudApi` (the server's JSON envelope), licence and trial (desktop), crash log, quit guard, file chooser
- `lib/widgets/`: shared console widgets (panels, buttons, glass, toasts, menus)
- `lib/screens/`: home (rail on tablets and desktops, bottom bar on phones) and account

Reused from SoleXpro: theme system, widgets, API client, account, licence, crash log and quit guard.

## Still to replace

- App icons and launch screens in `android/`, `ios/`, `macos/`, `windows/` still show the old artwork.
