# Removal of seeded data

The service no longer creates demonstration users, inventory, or appointments at startup. The existing isolated staging deployment removes its known legacy fixture dataset in a single transaction. Unknown accounts/catalog records, actual payment records, verified identities, sent notifications or a custom profile photo block deletion before changes are made. Staging remains read-only; it does not create fictional signups. Production is not enabled by this change.

The native UI reads public catalog and profile APIs rather than substituting hardcoded empty lists in preview. The staging health endpoint reports real database row counts for verification. No personal data is exposed by the count check. CI creates synthetic fixtures exclusively in its disposable local database to exercise the guard and real-time notification logic.
