import React, {
  ClipboardEventHandler,
  FocusEventHandler,
  KeyboardEventHandler,
  ReactNode,
  forwardRef,
} from 'react';
import { Editor } from 'slate';

import { CustomEditor, EditorChangeHandler, Toolbar } from '../../components/editor';
import * as css from './RoomComposer.css';
import { Line } from '../../components/ui';

type RoomComposerProps = {
  editor: Editor;
  editableName?: string;
  placeholder?: string;
  /** The textbox's accessible name, e.g. "Message #general"; defaults to the placeholder. */
  ariaLabel?: string;
  maxHeight?: string;
  /** Markdown mode: typed list markers continue on the next line. */
  markdown?: boolean;
  replyPreview?: ReactNode;
  linkPreview?: ReactNode;
  leadingAction?: ReactNode;
  floatingActions?: ReactNode;
  toolbarVisible?: boolean;
  toolbar?: ReactNode;
  onKeyDown?: KeyboardEventHandler;
  onKeyUp?: KeyboardEventHandler;
  onPaste?: ClipboardEventHandler;
  onChange?: EditorChangeHandler;
  onBlur?: FocusEventHandler;
};

export const RoomComposer = forwardRef<HTMLDivElement, RoomComposerProps>(
  (
    {
      editor,
      editableName,
      placeholder,
      ariaLabel,
      maxHeight,
      markdown,
      replyPreview,
      linkPreview,
      leadingAction,
      floatingActions,
      toolbarVisible,
      toolbar,
      onKeyDown,
      onKeyUp,
      onPaste,
      onChange,
      onBlur,
    },
    ref
  ) => (
    <section className={css.RoomComposer} aria-label="Message composer">
      <CustomEditor
        className={css.RoomComposerEditor}
        ref={ref}
        editableName={editableName}
        editor={editor}
        placeholder={placeholder}
        ariaLabel={ariaLabel}
        maxHeight={maxHeight}
        markdown={markdown}
        onKeyDown={onKeyDown}
        onKeyUp={onKeyUp}
        onPaste={onPaste}
        onChange={onChange}
        onBlur={onBlur}
        top={
          replyPreview || linkPreview ? (
            <>
              {replyPreview ? <div className={css.RoomComposerReply}>{replyPreview}</div> : null}
              {linkPreview ? <div className={css.RoomComposerReply}>{linkPreview}</div> : null}
            </>
          ) : undefined
        }
        before={
          leadingAction ? (
            <div className={css.RoomComposerLeadingAction}>{leadingAction}</div>
          ) : undefined
        }
        after={
          floatingActions ? (
            <div className={css.RoomComposerFloatingActions}>{floatingActions}</div>
          ) : undefined
        }
        bottom={
          toolbarVisible ? (
            <div className={css.RoomComposerToolbar}>
              <Line variant="Secondary" size="300" />
              {toolbar ?? <Toolbar />}
            </div>
          ) : undefined
        }
      />
    </section>
  )
);
