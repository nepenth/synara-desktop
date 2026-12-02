import React, { ReactNode } from 'react';
import { Box } from 'folds';
import { HorizonWash } from '../../components/ui';

type ClientLayoutProps = {
  children: ReactNode;
};
/**
 * The signed-in client's frame. Navigation lives in each route's list column
 * (its header switcher and bottom bar), so there is no rail beside it.
 * Hosts the opt-in continuous HorizonWash so it flows seamlessly across both
 * the sidebar header and right-hand workspace panes.
 */
export function ClientLayout({ children }: ClientLayoutProps) {
  // Positioned, so the opt-in HorizonWash and "What's new" card anchor cleanly.
  return (
    <Box grow="Yes" style={{ position: 'relative' }}>
      <HorizonWash />
      {children}
    </Box>
  );
}
