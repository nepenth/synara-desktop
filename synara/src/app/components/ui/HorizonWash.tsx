import React from 'react';
import * as css from '../../styles/Atmosphere.css';

/**
 * Opt-in continuous ambient horizon spanning the signed-in client frame.
 * Pure CSS visibility driven by `html[data-synara-atmosphere="on"]`.
 */
export function HorizonWash() {
  return <div className={css.HorizonWash} aria-hidden="true" data-testid="synara-horizon-wash" />;
}
