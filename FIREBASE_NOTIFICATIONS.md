# Free Vedora notifications

The account-specific inbox is independent of Firebase and is updated by authenticated server-sent events. Android background delivery uses Firebase Cloud Messaging (FCM HTTP v1), with generic lock-screen messages and the authenticated inbox as the source of truth. Push is opt-in and does not require SMS/WhatsApp subscriptions. Android 13+ requires notification permission. Force-stopped applications must be reopened.

## Real Firebase configuration

Create a Firebase project on the Spark plan; register Android applications com.vedora.nativeapp.customer and com.vedora.nativeapp.pandit. Download the matching google-services.json client configuration for each. Store the JSON in GitHub Actions secrets FIREBASE_CUSTOMER_GOOGLE_SERVICES_JSON and FIREBASE_PANDIT_GOOGLE_SERVICES_JSON. The build validates the package and generates Android client resources; without a config the APK remains inbox-only. Never place Firebase service account credentials in these secrets or in Android resources. Set FIREBASE_PROJECT_ID and FIREBASE_SERVICE_ACCOUNT_JSON as private Render environment values, using a service account authorized to send FCM HTTP v1 messages. Keep these credentials out of source and logs. Paid channels stay off unless explicitly enabled.

To verify: activate an authorized production environment, install the matching APK on a real Android device with Google Play services, sign in, enable Background push notifications under Account/Settings, grant permission, confirm a real authorized test appointment, check unread inbox and Android notification while foreground/background/terminated (not force-stopped), then disable push and log out. Verify no subsequent device notifications and that another customer cannot read the inbox. CI only exercises account scoping and code checks; no dummy data enters the deployed database.

The free Render plan may sleep; scheduled reminders and queued push delivery are not guaranteed while the service is asleep. No real background delivery is claimed until project configuration and device testing succeed.
