/* eslint-disable no-param-reassign */
import React, {
  ClipboardEventHandler,
  FocusEventHandler,
  KeyboardEventHandler,
  ReactNode,
  forwardRef,
  useCallback,
  useEffect,
  useState,
} from 'react';
import { Box, Text } from 'folds';
import { Descendant, Editor, createEditor } from 'slate';
import {
  Slate,
  Editable,
  withReact,
  RenderLeafProps,
  RenderElementProps,
  RenderPlaceholderProps,
} from 'slate-react';
import { withHistory } from 'slate-history';
import { BlockType } from './types';
import { RenderElement, RenderLeaf } from './Elements';
import { CustomElement } from './slate';
import * as css from './Editor.css';
import { toggleKeyboardShortcut } from './keyboard';
import { withComposer } from './composerEditor';
import { handleReplacementText } from './replacementText';
import { enableDesktopSpellcheck } from '../../utils/desktop';
import { useComposingCheck } from '../../hooks/useComposingCheck';
import { Scroll } from '../ui';

const initialValue: CustomElement[] = [
  {
    type: BlockType.Paragraph,
    children: [{ text: '' }],
  },
];

/** A new composer editor: Slate with React, history and the composer plugins. */
export const createComposerEditor = (): Editor =>
  withComposer(withReact(withHistory(createEditor())));

export const useEditor = (): Editor => {
  const [editor] = useState(createComposerEditor);
  return editor;
};

export type EditorChangeHandler = (value: Descendant[]) => void;
type CustomEditorProps = {
  className?: string;
  editableName?: string;
  /** The textbox's accessible name; defaults to the placeholder. */
  ariaLabel?: string;
  top?: ReactNode;
  bottom?: ReactNode;
  before?: ReactNode;
  after?: ReactNode;
  maxHeight?: string;
  spellCheck?: boolean;
  /** Markdown mode: typed list markers continue on the next line. */
  markdown?: boolean;
  editor: Editor;
  placeholder?: string;
  onKeyDown?: KeyboardEventHandler;
  onKeyUp?: KeyboardEventHandler;
  onChange?: EditorChangeHandler;
  onPaste?: ClipboardEventHandler;
  onBlur?: FocusEventHandler;
};
export const CustomEditor = forwardRef<HTMLDivElement, CustomEditorProps>(
  (
    {
      className,
      editableName,
      ariaLabel,
      top,
      bottom,
      before,
      after,
      maxHeight = '50vh',
      spellCheck = true,
      markdown = false,
      editor,
      placeholder,
      onKeyDown,
      onKeyUp,
      onChange,
      onPaste,
      onBlur,
    },
    ref
  ) => {
    useEffect(() => {
      editor.markdown = markdown;
    }, [editor, markdown]);

    const renderElement = useCallback(
      (props: RenderElementProps) => <RenderElement {...props} />,
      []
    );

    const renderLeaf = useCallback((props: RenderLeafProps) => <RenderLeaf {...props} />, []);

    const isComposing = useComposingCheck();
    const handleKeydown: KeyboardEventHandler = useCallback(
      (evt) => {
        // While an input method composes, Enter commits, Escape cancels and
        // Backspace edits the conversion. None of them may send, cancel a
        // reply or change block formatting.
        if (isComposing(evt)) return;
        onKeyDown?.(evt);
        const shortcutToggled = toggleKeyboardShortcut(editor, evt);
        if (shortcutToggled) evt.preventDefault();
      },
      [editor, isComposing, onKeyDown]
    );

    const handleDOMBeforeInput = useCallback(
      (evt: InputEvent) => handleReplacementText(editor, evt),
      [editor]
    );

    const renderPlaceholder = useCallback(
      ({ attributes, children }: RenderPlaceholderProps) => (
        // Slate inlines `opacity: 0.333` (2.2:1); the class sets an AA colour instead.
        <span
          {...attributes}
          style={{ ...attributes.style, opacity: 1 }}
          className={css.EditorPlaceholderContainer}
        >
          {/* Inner component to style the actual text position and appearance */}
          <Text as="span" className={css.EditorPlaceholderTextVisual} truncate>
            {children}
          </Text>
        </span>
      ),
      []
    );

    const spellCheckLanguage =
      typeof navigator === 'undefined' || !navigator.language ? undefined : navigator.language;

    return (
      <div className={className ? `${css.Editor} ${className}` : css.Editor} ref={ref}>
        <Slate editor={editor} initialValue={initialValue} onChange={onChange}>
          {top}
          <Box alignItems="Start">
            {before && (
              <Box className={css.EditorOptions} alignItems="Center" gap="100" shrink="No">
                {before}
              </Box>
            )}
            <Box className={css.EditorTextareaArea}>
              <Scroll
                className={css.EditorTextareaScroll}
                variant="SurfaceVariant"
                style={{ maxHeight }}
                size="300"
                visibility="Hover"
                hideTrack
              >
                <Editable
                  data-editable-name={editableName}
                  aria-label={ariaLabel ?? placeholder}
                  className={`${css.EditorTextarea} ${
                    after ? css.EditorTextareaWithFloatingOptions : ''
                  }`}
                  placeholder={placeholder}
                  renderPlaceholder={renderPlaceholder}
                  renderElement={renderElement}
                  renderLeaf={renderLeaf}
                  lang={spellCheck ? spellCheckLanguage : undefined}
                  autoCorrect={spellCheck ? 'on' : 'off'}
                  autoCapitalize={spellCheck ? 'sentences' : 'none'}
                  spellCheck={spellCheck}
                  onFocus={() => {
                    if (spellCheck) void enableDesktopSpellcheck();
                  }}
                  onDOMBeforeInput={handleDOMBeforeInput}
                  onKeyDown={handleKeydown}
                  onKeyUp={onKeyUp}
                  onPaste={onPaste}
                  onBlur={onBlur}
                />
              </Scroll>
              {after && <Box className={css.EditorFloatingOptions}>{after}</Box>}
            </Box>
          </Box>
          {bottom}
        </Slate>
      </div>
    );
  }
);
