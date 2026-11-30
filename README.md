# Vedora — Puja & Pandit Booking

The repository name is vendora; the product name is Vedora. Android package: in.vedora.app.

## Release status
This is Android release preparation. The Android client requires a real HTTPS deployment of the existing shared FastAPI backend and cannot work independently. Backend source transfer, production hosting, signing, payment and messaging configuration, device testing and store review remain outstanding. Do not publish the debug APK or unsigned release outputs.

## Build
Use JDK 17, Gradle 8.9, Android SDK 35, build tools 35.0.0. From the android folder run:
```
gradle -PVEDORA_URL=https://YOUR-HOST :app:assembleDebug
```
Provide the real HTTPS origin. Use your own securely stored release keystore to sign release builds. Never commit payment secrets, .env files, database files, passwords or signing keys.

## Planned application scope
Customer and Pandit registration, available appointment slots with server-side transactional locking, puja boxes and stock, admin panel, verified full/advance/balance payments, UPI and QR, chat/call, and server-side WhatsApp/SMS notifications. The shared backend must be deployed securely with a persistent database, demo mode disabled and unique admin credentials.

Uptodown submission is pending. Test the application on Android devices before submission.
