import React, { ComponentProps } from 'react';
import { as } from 'folds';
import classNames from 'classnames';

import * as css from './RoomInputPlaceholder.css';
import { Box } from '../../components/ui';

export const RoomInputPlaceholder = as<'div', ComponentProps<typeof Box>>(
  ({ className, ...props }, ref) => (
    <Box className={classNames(css.RoomInputPlaceholder, className)} {...props} ref={ref} />
  )
);
