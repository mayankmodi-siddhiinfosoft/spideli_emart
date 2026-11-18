/**
 * Shared types of the hosted payment gateways (MyCoolPay, MyPVIT, Sebpay CM, Sebpay GN).
 *
 * A payment's life: created -> pending -> paid | failed | cancelled | expired.
 * Only `paid` is final for good: a later answer never takes it back. A failed
 * Sebpay attempt can still turn into `paid` (the customer may retry on the
 * same checkout page), so the other end states may still move to `paid`.
 */

export type GatewayId = 'myCoolPay' | 'myPvit' | 'sebpayCm' | 'sebpayGn';

export type PaymentStatus = 'created' | 'pending' | 'paid' | 'failed' | 'cancelled' | 'expired' | 'mismatch';

/** What a provider says about a payment, in our words. */
export interface ProviderStatus {
  status: Exclude<PaymentStatus, 'created' | 'mismatch'>;
  /** The provider's own status word, kept for the admin. */
  providerStatus: string;
  /** The amount the provider says was paid, when it says one. */
  amount?: number;
  currency?: string;
}

export interface StartInput {
  paymentId: string;
  amount: number;
  currency: string;
  reason: string;
  lang: 'fr' | 'en';
  customer: { name?: string; phone?: string; email?: string };
  /** The gateway's country calling code (237, 241, 224), for local phone numbers. */
  callingCode?: string;
  /** The page the provider sends the customer back to (our `payReturn`). */
  returnUrl: string;
  /** Our callback for this gateway (its `payHook*` function). */
  callbackUrl: string;
}

export interface StartResult {
  /** The provider's id of the payment, used for every later status check. */
  providerRef: string;
  /** The hosted checkout page the app opens. */
  checkoutUrl: string;
}

/** A provider callback, checked and reduced to what the store needs. */
export interface CallbackResult {
  /** Our payment id, when the callback carries it. */
  paymentId?: string;
  /** The provider's id of the payment. */
  providerRef?: string;
  /** The HTTP answer the provider expects. */
  reply: { status: number; body: string; contentType: string };
}

/** fetch, injectable for tests. */
export type Http = (url: string, init?: RequestInit) => Promise<Response>;

export interface Adapter<C> {
  start(config: C, input: StartInput, http: Http): Promise<StartResult>;
  status(config: C, providerRef: string, http: Http): Promise<ProviderStatus>;
}

/** A gateway failure the app can show; `reason` is safe to show. */
export class GatewayError extends Error {
  constructor(
    readonly reason: string,
    readonly detail?: string,
  ) {
    super(detail ? `${reason}: ${detail}` : reason);
    this.name = 'GatewayError';
  }
}
