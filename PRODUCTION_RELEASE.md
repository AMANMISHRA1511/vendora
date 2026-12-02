# Production Android release and Uptodown

The preview build must not be submitted as a production application. The release workflow is manually triggered on main in the production environment. It checks the separate HTTPS production API, verified owner, live Razorpay or configured direct UPI with manual bank verification, Firebase configuration, secure cookies, and operator-confirmed durable database. Configuration checks are not evidence of real KYC/payment/device success.

The current free Render database expires December 30, 2026. Do not activate real customer data in that database. Use a durable PostgreSQL service with backups, test restore and confirm retention before setting PRODUCTION_DATABASE_CONFIRMED=1 on the production backend. Keep staging separate. No paid plan is enabled by this change.

Create the GitHub production environment and set VEDORA_PRODUCTION_ORIGIN as an environment variable. Store the official matching Firebase Android client JSONs in FIREBASE_CUSTOMER_GOOGLE_SERVICES_JSON and FIREBASE_PANDIT_GOOGLE_SERVICES_JSON. Generate or reuse a long-lived developer-owned Android release keystore privately. Keep an encrypted offline backup. Set VEDORA_SIGNING_KEYSTORE_BASE64, VEDORA_SIGNING_STORE_PASSWORD, VEDORA_SIGNING_KEY_PASSWORD, VEDORA_SIGNING_KEY_ALIAS and VEDORA_SIGNING_CERT_SHA256 as production environment secrets. Never commit signing keys, service-account credentials or verification secrets. The release build verifies the expected certificate and rejects the debug signer. It does not publish automatically.

After the signed artifacts are available, install them on actual Android devices (uninstall earlier debug builds if the signer differs). Test registration, verified owner onboarding, booking concurrency, stock, paid order verification/webhooks, refund/review flow, chat, notification delivery and logout. Test against legitimate controlled accounts; no seeded data in production. Review privacy policy and terms, accurate screenshots, permissions, provider disclosures and app metadata. Submit each verified release APK to the authenticated Uptodown developer account; publication remains subject to editorial review.

External requirements: durable database access, authorized identity provider, configured merchant payment method, Firebase project/service account, developer-controlled signing key, and Uptodown account authorization. These are not created or simulated by CI.

## Locked production service on Neon

Set `PRELAUNCH_MODE=1`, `DEMO_MODE=0`, `STAGING_MODE=0`, `REQUIRE_DATABASE_URL=1`, and `SECURE_COOKIE=1` for the separate pre-launch service. Use the direct TLS Neon connection (not a pooled endpoint) because startup migrations and the eventual LISTEN/NOTIFY connection require it. PRELAUNCH_MODE rejects business writes, never invokes the staging fixture cleanup, and keeps background delivery and live-listener threads stopped. The production readiness checks remain false until activation. Only disable the lock after verified owner onboarding is securely configured, durable backup and restore verification, real provider tests, and approved production activation. Free Render services sleep; Neon Free limits and restore history require monitoring and a backup plan. Do not use this pre-launch environment as an always-on public production service.

## Provider credential validation

The initial empty payment-settings row adopts the server Razorpay Key ID only after pre-launch is disabled and only when no online payment history exists. Existing merchant IDs are never automatically rotated. Online checkout requires the stored Key ID to match `RAZORPAY_KEY_ID` and both the server API secret and webhook secret. A merchant change requires reconciling pending payments before changing the server and owner configuration. Firebase readiness requires parseable service-account credentials belonging to the configured project; a configured project ID alone does not enable push. Tests use isolated CI fixtures and do not send real payments or push messages.

The verified Vedora Android client config is bundled; the official client JSON secrets remain optional overrides. CI validates package/project matching and rejects server credentials. Production still requires a separately authorized FCM server service account and stable Android signing credentials.

## One-time owner-controlled signing setup

On a private Linux terminal belonging to the repository owner, run `bash native/tools/bootstrap_signing.sh` after authenticating the official GitHub CLI (`gh auth login`). The script checks the exact repository and environment, refuses to overwrite existing signing secrets, generates a long-lived JKS signer with keytool, verifies the certificate, and pipes credentials directly to GitHub's encrypted secret API. It keeps the keystore and password under the owner-only `~/.vedora-signing` directory. Back up the directory in a separate encrypted offline location. Never use public CI logs, artifacts, Git, chat, or shared terminals for the private files. Run the manual `Vedora production signing validation` workflow to verify both passwords and the fingerprint without publishing. Restrict the production deployment environment to main. If bootstrap is interrupted after writing any secrets, recover from the original backup; never generate a replacement signing identity. Production activation still requires real KYC, payment, and notification tests.

## Private verified owner onboarding before release

The default pre-launch lock still rejects all business writes. Once an authorized verifier is configured, the operator can explicitly enable `OWNER_ONBOARDING_MODE=1` while retaining `PRELAUNCH_MODE=1`, `STAGING_MODE=0`, `DEMO_MODE=0`, HTTPS secure cookies and the production PostgreSQL database. Configure a private setup invitation and the real provider's verification settings first. Visit `/owner-onboarding` for the one-time private setup form. The only new allowed business write is single-owner registration with the valid signed PAN/identity receipt and invitation. No customers, appointments, payments, messages, notifications or public owner data are enabled. The readiness endpoint exposes `owner_identity_recorded` separately from `verified_owner`; production release still fails while pre-launch is active. Never use CI receipts in a deployed environment. Disable the onboarding flag after the verified owner has registered. This administrative page is not a customer web storefront.

Direct UPI is an alternative to Razorpay. The release check accepts a configured UPI ID or QR, but real bank receipt verification and controlled transaction testing are still required. Never approve a reference alone. The prelaunch lock remains mandatory until authorized activation.


## Multi-Pandit deployment

Set VEDORA_MULTI_PANDIT=1 for the shared Vedora platform. Customer and Pandit accounts register normally. The privileged global-owner signup route is closed. The release workflow checks connected PostgreSQL live events, merchant-scoped checkout, secure cookies, durable storage and Firebase delivery configuration. No global KYC receipt is required. Each Pandit explicitly configures their own UPI/QR or pay-later terms. Earlier single-owner instructions above apply only to the separate single-owner deployment mode.

## Vedora 0.6.0 store submission draft

**Vedora Customer** · Lifestyle. Register with your Pandit’s invitation code to view their puja services, available times and products. Review fees, enter the ceremony address, track orders and message your Pandit. Payment methods depend on the linked merchant. Direct UPI references await bank verification.

**Vedora Pandit** · Business. Manage your own customer list, service area, ceremonies, appointment fee, slots, product photos, stock, UPI details and payment reviews. Share your invitation code from account settings. Notifications require device permission and an available delivery service.

Version 0.6.0 adds merchant-specific checkout, stock and slot protection, availability editing, eligible booking cancellation and payment status in order history. Privacy policy: https://vedora-production.onrender.com/static/privacy.html. The release workflow is manual and checks live readiness before signing. Use screenshots from a tested production build, confirm both package IDs against existing store drafts and record the editorial submission status separately for each listing.
