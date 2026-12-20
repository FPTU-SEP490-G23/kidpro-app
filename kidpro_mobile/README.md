# kidpro_mobile

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Connecting to the deployed backend

The mobile app sends face check-in and liveness requests to the application
backend at `https://api.kidpro.id.vn`. The backend calls the private AI service
over its Docker network, so the app must not connect to port `8000`.

The production hostname is the default. It can also be overridden with
`--dart-define=BASE_URL` when running or building:

```bash
flutter run --dart-define=BASE_URL=https://api.kidpro.id.vn
flutter build apk --release --dart-define=BASE_URL=https://api.kidpro.id.vn
```

Do not expose or configure the AI service port `8000` in the mobile app.
