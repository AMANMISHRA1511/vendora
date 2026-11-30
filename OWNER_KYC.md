# Owner identity verification (integration boundary)

Production owner registration fails closed until a lawful, authorized identity-verification integration is configured. No raw PAN/Aadhaar numbers, card images, OTPs or biometrics are accepted by the owner registration API.

The contracted verification service must perform real PAN validation and consent-based Aadhaar offline verification or a viable alternative (passport, driving licence, voter ID). It must verify identity/name, explain purpose and alternatives in the user's language, and issue a signed receipt only on successful checks. This adapter is NOT yet connected to any provider or UIDAI service.

Configure privately: OWNER_SETUP_TOKEN (32+ random characters), OWNER_KYC_RECEIPT_SECRET (32+ random bytes, separate from setup token), OWNER_KYC_AUDIENCE (unique per installation), OWNER_KYC_START_URL (approved HTTPS onboarding page). Do not put secrets in app source or GitHub. Receipt format: base64url(JSON, no padding) + "." + base64url(HMAC-SHA256(secret, encoded payload)). Exact payload fields: aud, name, email, pan_verified (true), identity_verified (true), identity_method, consent_at, verified_at, expires (Unix seconds, max 24h after verification), nonce (unique random 24+ chars). A successful registration stores only identity method, timestamps and a hash of the receipt nonce. Never include document numbers. No client-generated attestations. The verified receipt is bound to a specific deployment/name/email.

New production database must be separate from staging, with DEMO_MODE=0, STAGING_MODE=0, REQUIRE_DATABASE_URL=1, SECURE_COOKIE=1. No automatic unverified admin creation on new installations. Previously registered owners are not retroactively verified by this patch; any existing production owners need separate verification before claiming a verified badge. Customer registration unchanged.

Before enabling real onboarding, connect the authorized provider, review applicable UIDAI and data protection obligations, privacy notices/consent, retention and deletion procedures, then test with the provider's authorized sandbox. Do not claim live verification yet.
