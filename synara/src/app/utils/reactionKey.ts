/**
 * Reaction keys compared the way synara-core's `fold_reaction_key` does.
 *
 * Clients disagree on the presentation selectors U+FE0F (emoji style) and
 * U+FE0E (text style): "❤️" is sent as U+2764 U+FE0F by some and as bare
 * U+2764 by others, emojibase 18 writes 152 emoji without U+FE0F, and each
 * part of a ZWJ sequence may or may not carry one. Core shows every spelling
 * under one pill, so a key picked in the emoji board may be another spelling
 * of a pill already on the row. Skin tones and ZWJ are kept: they make a
 * different emoji.
 */
const PRESENTATION_SELECTORS = /[︎️]/g;

export const foldReactionKey = (key: string): string =>
  key.includes('️') || key.includes('︎') ? key.replace(PRESENTATION_SELECTORS, '') : key;

export const sameReactionKey = (left: string, right: string): boolean =>
  left === right || foldReactionKey(left) === foldReactionKey(right);

/** The entry for `key` in a row's reactions, whichever spelling the pill shows. */
export const findReactionByKey = <T extends { key: string }>(
  reactions: readonly T[],
  key: string
): T | undefined =>
  reactions.find((reaction) => reaction.key === key) ??
  reactions.find((reaction) => sameReactionKey(reaction.key, key));
