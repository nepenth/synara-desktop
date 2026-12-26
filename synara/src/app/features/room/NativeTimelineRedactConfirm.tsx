import React from 'react';
import { ConfirmDialog } from '../../components/confirm-dialog';
import { REDACT_CONFIRM_COPY } from './nativeTimelineRedact';

type NativeTimelineRedactConfirmProps = {
  onRemove: () => void;
  onCancel: () => void;
};

/**
 * Asks before a message is redacted for everyone. Cancel is the default and
 * holds focus when the dialog opens; Escape and a click outside also cancel.
 * The row puts focus back on its menu button once the dialog is gone.
 */
export function NativeTimelineRedactConfirm({
  onRemove,
  onCancel,
}: NativeTimelineRedactConfirmProps) {
  return (
    <div data-native-timeline-redact-confirm="true">
      <ConfirmDialog
        title={REDACT_CONFIRM_COPY.question}
        confirmLabel={REDACT_CONFIRM_COPY.remove}
        cancelLabel={REDACT_CONFIRM_COPY.cancel}
        tone="critical"
        showClose={false}
        setReturnFocus={false}
        onConfirm={onRemove}
        onCancel={onCancel}
      />
    </div>
  );
}
