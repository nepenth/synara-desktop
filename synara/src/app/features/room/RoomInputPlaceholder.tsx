import React, { ComponentProps } from 'react';
import { as, Box } from '../../components/ui';
import classNames from 'classnames';

import * as css from './RoomInputPlaceholder.css';

export const RoomInputPlaceholder = as<'div', ComponentProps<typeof Box>>(
  ({ className, ...props }, ref) => (
    <Box className={classNames(css.RoomInputPlaceholder, className)} {...props} ref={ref} />
  )
);
