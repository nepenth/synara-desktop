/**
 * One-time notice about how the last password sign-in went. Native reports
 * `replacedLeftoverStore` when the sign-in removed local data an earlier
 * session left on this device (never for finishing a confirmed log out, a
 * fresh device, or a reused one); the client shell shows it once.
 */
export const REPLACED_LEFTOVER_STORE_NOTICE =
  'Local data from an earlier session on this device was removed. Encrypted messages come back from your key backup.';

let pending = false;

/** Called with each successful sign-in's outcome; a later sign-in replaces it. */
export const recordSignInOutcome = (replacedLeftoverStore: boolean): void => {
  pending = replacedLeftoverStore;
};

/** The notice to show, once: a second call returns undefined. */
export const takeSignInNotice = (): string | undefined => {
  if (!pending) return undefined;
  pending = false;
  return REPLACED_LEFTOVER_STORE_NOTICE;
};
