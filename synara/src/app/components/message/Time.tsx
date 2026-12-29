import React, { ComponentProps } from 'react';
import { as } from 'folds';
import { timeDayMonYear, timeHourMinute, today, yesterday } from '../../utils/time';
import { Text } from '../ui';

export type TimeProps = {
  compact?: boolean;
  ts: number;
  hour24Clock: boolean;
  dateFormatString: string;
};

/**
 * Renders a formatted timestamp, supporting compact and full display modes.
 *
 * Displays the time in hour:minute format if the message is from today, yesterday, or if `compact` is true.
 * For older messages, it shows the date and time.
 *
 * @param {number} ts - The timestamp to display.
 * @param {boolean} [compact=false] - If true, always show only the time.
 * @param {boolean} hour24Clock - Whether to use 24-hour time format.
 * @param {string} dateFormatString - Format string for the date part.
 * @returns {React.ReactElement} A <Text as="time"> element with the formatted date/time.
 */
export const Time = as<'span', TimeProps & ComponentProps<typeof Text>>(
  ({ compact, hour24Clock, dateFormatString, ts, style, ...props }, ref) => {
    const formattedTime = timeHourMinute(ts, hour24Clock);

    let time: string;
    if (compact) {
      time = formattedTime;
    } else if (today(ts)) {
      time = formattedTime;
    } else if (yesterday(ts)) {
      time = `Yesterday ${formattedTime}`;
    } else {
      time = `${timeDayMonYear(ts, dateFormatString)} ${formattedTime}`;
    }

    return (
      // Opaque secondary text, not a muted priority: secondary at 0.75 opacity was 3.3:1.
      <Text
        as="time"
        style={{
          flexShrink: 0,
          color: 'var(--synara-content-secondary)',
          fontVariantNumeric: 'tabular-nums',
          ...style,
        }}
        size="T200"
        // Text's props are typed for its default element, which has no dateTime.
        {...{ dateTime: new Date(ts).toISOString() }}
        {...props}
        ref={ref}
      >
        {time}
      </Text>
    );
  }
);
