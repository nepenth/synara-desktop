import { useEffect } from 'react';
import { installInteractionOrigin } from '../utils/interactionOrigin';
import { installPopOutMotion } from '../utils/popOutMotion';

/**
 * Starts the app-wide transient movements (see `utils/motion.ts`): it
 * records where the user's last action happened, and makes each menu and
 * popover grow out of that place. Mount once, at the app root, with the
 * element folds renders its pop-outs into.
 */
export function useTransientMotion(portal: Element | undefined): void {
  useEffect(() => {
    const stopOrigin = installInteractionOrigin(document);
    const stopPopOuts = installPopOutMotion(portal ?? document.body);
    return () => {
      stopPopOuts();
      stopOrigin();
    };
  }, [portal]);
}
