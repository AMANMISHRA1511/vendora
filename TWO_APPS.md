# Vedora: two connected Android applications

Customer app: in.vedora.customer (debug suffix .staging), public storefront and customer login.
Pandit app: in.vedora.pandit (debug suffix .staging), private owner workspace at /owner.

Both apps point to the same HTTPS backend for a single Pandit Ji storefront. Each independent production installation must use its own PostgreSQL database, origin, owner setup invitation and merchant credentials; do not share customer tables across owners. Multi-tenant provisioning/routing in one published app is not yet implemented. Existing public preview uses demonstration records and blocks real payments and external messages. It is not production.

For a fresh production instance, configure DEMO_MODE=0, STAGING_MODE=0, SECURE_COOKIE=1, REQUIRE_DATABASE_URL=1, DATABASE_URL and a privately delivered OWNER_SETUP_TOKEN with at least 32 random characters. Owner registration is invitation-only and allowed only when no owner exists. The owner can update the display name, service area, fee and photo; customer storefront reads that profile. Do not commit secrets. Production keys, webhooks, privacy/security review, persistent hosting and release signing must be completed before app store submissions. Build both flavors with assembleCustomerDebug and assemblePanditDebug; production releases require securely managed keystore and production origin.
