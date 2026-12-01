# Checkout Sessions: iOS bugs found by comparing against Android

This folder records iOS Checkout bugs found by checking each Android bug in the [Mobile Checkout Elements Bug Tracker](https://docs.google.com/document/d/1bV3WyCppVILnOFxwnyVmY0bFxOTO_5gd3LsZ0xzLrD0/edit) and the [private preview bug bash doc](https://docs.google.com/document/d/1NOs05ny3S_QYwwmsQt7Tk7iRYMxWY1mM955HhTfcHqo/edit?tab=t.zcgjhmlu28pt) against iOS. "Android #N" refers to entry N in the tracker, and "Android P#" is the priority humans set on the Android bug, where one is set (as of Dec 1, 2026). "iOS P#" is Yuki Tokuhiro's call for the iOS bug, not taken from Android.

For the other direction (iOS bugs that also affect Android), see [stripe-android's `bug-bash/checkout-parity/README.md`](https://github.com/stripe/stripe-android/blob/yuki/checkout-android-parity-bugs/bug-bash/checkout-parity/README.md).

All results were checked against master [`7cdc9ed7f01`](https://github.com/stripe/stripe-ios/commit/7cdc9ed7f01e8001736e084c0f1e02d90088c30e) on an iOS 18.5 simulator. The live tests use the test backend with no network stubs.

| # | Bug | Android counterpart | Android P# | iOS P# (Yuki's call) | Status | Evidence |
|---|---|---|---|---|---|---|
| [1](#1-a-failed-apple-pay-payment-leaves-the-wallets-tax-region-so-the-next-card-payment-fails) | A failed Apple Pay payment leaves the wallet's tax region, so the next card payment fails | Android #37 (Google Pay cancel) | None set | P1 | Fixed in [#7764](https://github.com/stripe/stripe-ios/pull/7764) | Stubbed test + live test |
| [2](#2-updateemail-accepts-an-invalid-email) | `updateEmail` accepts an invalid email | Bug bash row "no validation on email address" (fixed on Android) | P2 | Not set | Reproduces | Live test |
| [3](#3-a-payment-method-isnt-reselected-after-a-currency-round-trip) | A payment method isn't reselected after a currency round trip | Bug bash row "Ideal no longer selected" after EUR→USD→EUR | None set | P3 | Same behavior as Android | Live test |

All three tests fail on master, which is the bug:

```bash
ci_scripts/run_tests.rb \
  --test StripePaymentSheetTests/CheckoutApplePayContextTests/testDismissAfterFailedPaymentRestoresTaxRegion \
  --test StripePaymentSheetTests/CheckoutAndroidParityReproTests/testCardPaymentAfterWalletChangedTaxRegionCompletes \
  --test StripePaymentSheetTests/CheckoutAndroidParityReproTests/testUpdateEmailRejectsInvalidEmail \
  --test StripePaymentSheetTests/EmbeddedPaymentElementTest/testUpdateRestoresSelectionWhenPaymentMethodBecomesAvailableAgain
```

---

## 1. A failed Apple Pay payment leaves the wallet's tax region, so the next card payment fails

**Status:** Fixed in [#7764](https://github.com/stripe/stripe-ios/pull/7764), merged as [`21ef7b5a65e`](https://github.com/stripe/stripe-ios/commit/21ef7b5a65ef6838feefe6972cd96fc3ef3cb345). #7764 adds a test that covers every way Apple Pay can end; without the fix, the three endings after a failed or canceled payment fail. The live repro below sets the wallet's tax region directly instead of going through Apple Pay, so it doesn't exercise the fix and still fails.

**Android counterpart:** Android #37, "Canceling Google Pay leaves tax and totals for the wallet's address, so the next card payment fails". iOS handles the plain cancel correctly. The bug is only on the path where the Apple Pay payment fails and the customer then dismisses the sheet.

**If:** Automatic tax uses the shipping address, and the session's shipping address is A. The customer opens Apple Pay (Express Checkout Element or Payment Element), and Apple Pay reports a shipping address B in another tax jurisdiction, which becomes the tax region. The Apple Pay payment then fails (for example, a decline), and the customer dismisses the sheet. Then they pay with a card in Payment Element.

**Actual:** The session keeps B's tax and total while `session.shippingAddress` is still A. The card confirm sends B's total as the expected amount and A as the shipping address. The server recalculates tax from A and rejects it:

> `checkout_expected_amount_does_not_match_amount_due`: The expected amount ($20.00 usd) does not match the amount due today ($22.05 usd) at Checkout confirmation.

**Retrying doesn't help.** I extended the live test to keep going after the first failure. That extended version isn't committed; the committed test stops at the first failure.

| Customer action after the first failure | Result |
|---|---|
| Retries the card payment, twice | Same `checkout_expected_amount_does_not_match_amount_due` error each time. The client total stays at B's $20.00, because iOS doesn't refresh the session after this failure. |
| Re-enters the same shipping address A | Same error. `updateShippingAddress` skips an address equal to the current one, so the tax region isn't resynced. |
| Changes to a different shipping address | Payment completes ($21.73, taxed for the new address). |

So the customer can't pay by card unless they change their shipping address, or the merchant reloads the checkout. That's why this is P1.

**Expected:** Dismissing the sheet restores the tax region to A, as it does when the customer cancels without paying, and the card payment succeeds.

**Root cause:** [`CheckoutApplePayContext.paymentAuthorizationControllerDidFinish`](https://github.com/stripe/stripe-ios/blob/7cdc9ed7f01e8001736e084c0f1e02d90088c30e/StripePaymentSheet/StripePaymentSheet/Source/PaymentSheet/Checkout/CheckoutApplePayContext.swift#L185-L210) calls [`restoreInitialTaxRegionIfNecessary`](https://github.com/stripe/stripe-ios/blob/7cdc9ed7f01e8001736e084c0f1e02d90088c30e/StripePaymentSheet/StripePaymentSheet/Source/PaymentSheet/Checkout/CheckoutApplePayContext.swift#L637-L648) only in the `.notStarted` case. The `.error` case, reached after a failed payment, dismisses and returns the failure without restoring the tax region the sheet changed.

**Repro tests:**
- `CheckoutApplePayContextTests.testDismissAfterFailedPaymentRestoresTaxRegion` (stubbed) shows the mechanism. The tax region is 10001, the sheet moves it to 94107, the payment fails, and the sheet is dismissed. It fails with the tax region still 94107 instead of 10001.
- `CheckoutAndroidParityReproTests.testCardPaymentAfterWalletChangedTaxRegionCompletes` (live, merchant `us_tax`) shows the impact. It sets shipping address A (Los Angeles, CA 90001), then sets the tax region to B (Portland, OR 97204) through the same wallet updater call Apple Pay uses while its sheet is open. It then confirms a card. It fails with the expected-amount error above.

**Not checked:** I didn't run the full flow through the Apple Pay sheet with a declining card. The live test sets the tax region the way the sheet does, but doesn't present the sheet.

## 2. `updateEmail` accepts an invalid email

**Android counterpart:** bug bash row from Jesse Andersen, "[Android] Payment element - view: There appears to be no validation on email address". Rated P2 ("Need to add client side validation") and fixed on Android in [`a1b99847b5`](https://github.com/stripe/stripe-android/commit/a1b99847b5) "Validate email client-side in CheckoutElementsController.updateEmail".

**If:** A session has no server email, and the merchant calls `checkout.updateEmail("not-an-email")`.

**Actual:** The call succeeds and the invalid string becomes the session's email. The server only rejects it later, at confirm.

**Expected:** `updateEmail` throws for a value that isn't an email address, as Android now does, so the merchant can show the error before the customer tries to pay.

**Root cause:** [`CheckoutElementsController.updateEmail`](https://github.com/stripe/stripe-ios/blob/7cdc9ed7f01e8001736e084c0f1e02d90088c30e/StripePaymentSheet/StripePaymentSheet/Source/PaymentSheet/Checkout/CheckoutElementsController.swift#L266-L286) checks only that the email can be set locally, that it changed, and that no sheet is open. It never validates the format. `STPEmailAddressValidator` exists in StripeUICore but isn't used here. `configuration.defaults.email` is also applied without validation.

**Repro test:** `CheckoutAndroidParityReproTests.testUpdateEmailRejectsInvalidEmail` (live) fails with "updateEmail accepted an invalid email".

## 3. A payment method isn't reselected after a currency round trip

**Android counterpart:** bug bash row from Tyler Clawson: select a EUR-only payment method (iDEAL), switch the Currency Selector to USD, then back to EUR, and iDEAL is no longer selected. It was raised as a question ("Should we keep the PM selected after returning to EUR?") with no decision or priority recorded.

**If:** A payment method is selected, a session update makes it unavailable (for example, a currency switch), and a later update makes it available again.

**Actual:** Nothing is selected after it comes back. Unlike Android, iOS also clears the form cache, so a form-based method such as iDEAL loses the details the customer entered.

**Expected:** Needs a product decision. If the answer to the Android question is "yes, keep it", both platforms need the change. Rated P3 (Yuki's call).

**Root cause:** On each update, [`EmbeddedPaymentElement`](https://github.com/stripe/stripe-ios/blob/7cdc9ed7f01e8001736e084c0f1e02d90088c30e/StripePaymentSheet/StripePaymentSheet/Source/PaymentSheet/Embedded/EmbeddedPaymentElement.swift#L206-L271) clears its form cache and keeps the previous selection only if that row is still displayed. Once the selection is dropped, nothing remembers it for a later update. FlowController, used by Payment Element's sheet, likewise reseeds only from its current payment option. Checkout applies these updates on every session change.

**Repro test:** `EmbeddedPaymentElementTest.testUpdateRestoresSelectionWhenPaymentMethodBecomesAvailableAgain` (live). It selects Cash App Pay (USD only), updates to EUR, then back to USD. It fails because nothing is selected. Cash App Pay stands in for iDEAL because it selects without a form.

---

## Checked and not affected on iOS

- **Skipped before testing:**
  - The tracker already has an iOS counterpart: Android #14 (iOS #23), #15 (iOS #11), #44 (iOS #24), and the bug bash rows about saved-card billing edits, email updates dropping the card, and web Link email (iOS #22, #11, #6).
  - The entry already compares both platforms: Android #50, #53, #54, and the inconsistency entries #55–58.
  - Won't fix, or Android docs only: Android #16–19.
  - Android-only UI or playground issues, false alarms, or issues already known on both platforms.
- **Tested against the live backend:**
  - Android #12, card variant (save checkbox offered when card `setup_future_usage` is none): not reachable. The backend rejects `payment_method_options[card][setup_future_usage]=none`. The SEPA variant doesn't apply, because iOS hides SEPA's checkbox when `setup_future_usage` is none.
  - Klarna form email different from the Checkout email (bug bash): not affected. `CheckoutAndroidParityReproTests.testKlarnaConfirmAcceptsFormEmailDifferentFromCheckoutEmail` passes, and the server returns Klarna's redirect.
- **Docs:** Android #20 (migration guide's `payment_intent_data` recipe) is fixed in the shared migration partial, which covers iOS too.
- **Not affected, from reading the code:**
  - Tracker: Android #13, #33, #35, #36, #37's plain-cancel path, #38, #39, #41, #48, #49.
  - Bug bash rows:
    - Canceling 3DS2 discards the card.
    - `taxAmounts` is null.
    - A failed confirm that adds a customer resets the selection.
    - Wallet line items mention tax when tax is off.
    - "wa"/"Washington" state normalization in the forms.
  - Completed while the session is still Open: happens only when polling times out, which iOS does deliberately.
