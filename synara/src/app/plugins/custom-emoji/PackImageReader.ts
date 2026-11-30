import { IImageInfo } from '../../../types/matrix/common';
import { ImageUsage, PackImage } from './types';

/** A pack image address: an `mxc://` URI and nothing else. */
const PACK_IMAGE_URL = /^mxc:\/\/[A-Za-z0-9.:[\]-]+\/[A-Za-z0-9_-]+$/;

/**
 * Whether `url` can be a custom emoji or sticker source. Pack content is
 * room state anyone with the power level can write: a URL with quotes or
 * markup would otherwise be written into the HTML of a message the person
 * sends with that emoji.
 */
export const isPackImageUrl = (url: unknown): url is string =>
  typeof url === 'string' && url.length <= 1024 && PACK_IMAGE_URL.test(url);

export class PackImageReader {
  public readonly shortcode: string;

  public readonly url: string;

  private readonly image: Omit<PackImage, 'url'>;

  constructor(shortcode: string, url: string, image: Omit<PackImage, 'url'>) {
    this.shortcode = shortcode;
    this.url = url;

    this.image = image;
  }

  static fromPackImage(shortcode: string, image: PackImage): PackImageReader | undefined {
    // `images` values come from room state: skip anything that is not an
    // image object with an mxc URL instead of throwing in every consumer.
    if (!image || typeof image !== 'object' || Array.isArray(image)) return undefined;
    const { url } = image;

    if (!isPackImageUrl(url)) return undefined;

    return new PackImageReader(shortcode, url, image);
  }

  get body(): string | undefined {
    const { body } = this.image;
    return typeof body === 'string' ? body : undefined;
  }

  get info(): IImageInfo | undefined {
    return this.image.info;
  }

  get usage(): ImageUsage[] | undefined {
    const usg = this.image.usage;
    if (!Array.isArray(usg)) return undefined;

    const knownUsage = usg.filter((u) => u === ImageUsage.Emoticon || u === ImageUsage.Sticker);

    return knownUsage.length > 0 ? knownUsage : undefined;
  }

  get content(): PackImage {
    return {
      url: this.url,
      body: this.image.body,
      usage: this.image.usage,
      info: this.image.info,
    };
  }
}
