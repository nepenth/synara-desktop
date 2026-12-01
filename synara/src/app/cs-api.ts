import { trimTrailingSlash } from './utils/common';

export enum AutoDiscoveryAction {
  PROMPT = 'PROMPT',
  IGNORE = 'IGNORE',
  FAIL_PROMPT = 'FAIL_PROMPT',
  FAIL_ERROR = 'FAIL_ERROR',
}

export type AutoDiscoveryError = {
  host: string;
  action: AutoDiscoveryAction;
};

export type AutoDiscoveryRtcFocus =
  | {
      type: 'livekit';
      livekit_service_url?: string;
    }
  | {
      type: string;
      [key: string]: unknown;
    };

export type AutoDiscoveryInfo = Record<string, unknown> & {
  'm.homeserver': {
    base_url: string;
  };
  'm.identity_server'?: {
    base_url: string;
  };
  'org.matrix.msc2965.authentication'?: {
    account?: string;
    issuer?: string;
  };
  'org.matrix.msc4143.rtc_foci'?: AutoDiscoveryRtcFocus[];
  'm.rtc_foci'?: AutoDiscoveryRtcFocus[];
};

const isLoopbackHostname = (hostname: string): boolean =>
  hostname === 'localhost' ||
  hostname === '127.0.0.1' ||
  hostname === '[::1]' ||
  hostname === '::1';

/** Remote homeservers must use TLS; plain HTTP is reserved for local development. */
export const normalizeSecureHomeserverUrl = (value: string): string | undefined => {
  try {
    const parsed = new URL(value.trim());
    if (
      !parsed.hostname ||
      parsed.username ||
      parsed.password ||
      parsed.search ||
      parsed.hash ||
      (parsed.protocol !== 'https:' &&
        !(parsed.protocol === 'http:' && isLoopbackHostname(parsed.hostname)))
    ) {
      return undefined;
    }
    return trimTrailingSlash(parsed.toString());
  } catch {
    return undefined;
  }
};

export type SpecVersions = {
  versions: string[];
  unstable_features?: Record<string, boolean>;
};
