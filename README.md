# Vedora — Puja & Pandit Booking

Android application and shared FastAPI backend release preparation.

The application scope is customer/Pandit registration, appointment availability and transactional slot locking, puja-box inventory and orders, admin management, verified full/advance/balance payments, and server-side WhatsApp/SMS notifications. The Android package ID in the existing source project is `in.vedora.app`.

**Release status:** This repository is being initialized. A compiled APK, production backend, live payment/messaging credentials and store submission are not yet available. Do not treat this as a deployed app.

## Security and deployment

- Do not commit .env files, payment credentials, customer data, database files or signing keys.
- Use a persistent shared database, HTTPS and unique administrator credentials; disable demo mode before public deployment.
- Android builds need a verified HTTPS backend URL and the developer's private release signing key. Test payments, slot locking, inventory, and Android installation before distribution.
- Uptodown submission requires a working, tested release build and developer account access.
