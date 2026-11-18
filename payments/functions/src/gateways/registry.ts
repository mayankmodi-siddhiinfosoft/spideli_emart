import { defineSecret } from 'firebase-functions/params';
import { GatewayError, GatewayId } from '../types';
import { MyCoolPayConfig } from './mycoolpay';
import { MyPvitConfig } from './mypvit';
import { SebpayConfig } from './sebpay';

/**
 * The four gateways: where their public settings live (settings/{doc}, read
 * by every app, never holding a key), the one country and currency each
 * serves, and the Secret Manager secret that holds their keys (one JSON
 * value each, set with `firebase functions:secrets:set <NAME>`).
 */
export interface GatewayInfo {
  id: GatewayId;
  /** settings/{settingsDoc}: enable, isSandbox, name, image, regionIds, countryCode. */
  settingsDoc: string;
  /** ISO 3166 alpha-2 of the one country it serves. */
  country: string;
  currency: string;
  /** Country calling code, put in front of a local phone number. */
  callingCode: string;
  secret: ReturnType<typeof defineSecret>;
  /** The HTTPS function the provider calls. */
  hookName: string;
}

export const secrets = {
  myCoolPay: defineSecret('PAY_MYCOOLPAY'),
  myPvit: defineSecret('PAY_MYPVIT'),
  sebpayCm: defineSecret('PAY_SEBPAY_CM'),
  sebpayGn: defineSecret('PAY_SEBPAY_GN'),
  /**
   * A random value of its own (e.g. `openssl rand -hex 32`), used only to
   * seal payment records and encrypt the cached MyPVIT key: changing a
   * provider's keys then never breaks a payment in progress.
   */
  seal: defineSecret('PAY_SEAL_KEY'),
};

export const GATEWAYS: Record<GatewayId, GatewayInfo> = {
  myCoolPay: { id: 'myCoolPay', settingsDoc: 'mycoolpay_settings', country: 'CM', currency: 'XAF', callingCode: '237', secret: secrets.myCoolPay, hookName: 'payHookMycoolpay' },
  myPvit: { id: 'myPvit', settingsDoc: 'mypvit_settings', country: 'GA', currency: 'XAF', callingCode: '241', secret: secrets.myPvit, hookName: 'payHookMypvit' },
  sebpayCm: { id: 'sebpayCm', settingsDoc: 'sebpay_cm_settings', country: 'CM', currency: 'XAF', callingCode: '237', secret: secrets.sebpayCm, hookName: 'payHookSebpayCm' },
  sebpayGn: { id: 'sebpayGn', settingsDoc: 'sebpay_gn_settings', country: 'GN', currency: 'GNF', callingCode: '224', secret: secrets.sebpayGn, hookName: 'payHookSebpayGn' },
};

export const isGatewayId = (v: unknown): v is GatewayId => typeof v === 'string' && Object.prototype.hasOwnProperty.call(GATEWAYS, v);

/** Every secret, for functions that serve all four gateways. */
export const allSecrets = Object.values(secrets);

function parse<T>(id: GatewayId, raw: string | undefined): T {
  if (!raw || !raw.trim()) throw new GatewayError('gateway_not_configured', `${GATEWAYS[id].secret.name} is empty`);
  try {
    return JSON.parse(raw) as T;
  } catch {
    throw new GatewayError('gateway_not_configured', `${GATEWAYS[id].secret.name} is not JSON`);
  }
}

const need = (id: GatewayId, ok: boolean, what: string) => {
  if (!ok) throw new GatewayError('gateway_not_configured', `${GATEWAYS[id].secret.name}: ${what} missing`);
};

export function myCoolPayConfig(raw = secrets.myCoolPay.value()): MyCoolPayConfig {
  const c = parse<MyCoolPayConfig>('myCoolPay', raw);
  need('myCoolPay', !!c.publicKey && !!c.privateKey, 'publicKey/privateKey');
  return c;
}

export function myPvitConfig(raw = secrets.myPvit.value()): MyPvitConfig {
  const c = parse<MyPvitConfig>('myPvit', raw);
  need('myPvit', !!c.accountCode && !!c.password, 'accountCode/password');
  const k = c.codes ?? ({} as MyPvitConfig['codes']);
  need('myPvit', !!k.secret && !!k.link && !!k.status && !!k.callback && !!k.successRedirect && !!k.failedRedirect, 'codes.{secret,link,status,callback,successRedirect,failedRedirect}');
  return c;
}

export function sebpayConfig(id: 'sebpayCm' | 'sebpayGn', raw = secrets[id].value()): SebpayConfig {
  const c = parse<SebpayConfig>(id, raw);
  need(id, !!c.publicKey && !!c.secretKey, 'publicKey/secretKey');
  return c;
}

/** The key that seals payment records (PAY_SEAL_KEY); refused when missing or short. */
export function sealKey(raw = secrets.seal.value()): string {
  const key = (raw ?? '').trim();
  if (key.length < 32) throw new GatewayError('gateway_not_configured', 'PAY_SEAL_KEY is missing or shorter than 32 characters');
  return key;
}
