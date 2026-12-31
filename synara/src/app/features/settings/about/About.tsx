import React from 'react';
import { Icon, Icons, Box, Button, Text } from '../../../components/ui';
import { config } from '../../../theme';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle, SettingsQuietControl } from '../styles.css';
import { SynaraMark } from '../../../pages/auth/SynaraMark';
import {
  APP_VERSION,
  SYNARA_BUYMEACOFFEE_URL,
  SYNARA_KOFI_URL,
  SYNARA_PRIVACY_URL,
  SYNARA_PROJECT_URL,
  SYNARA_SOURCE_CODE_URL,
  SYNARA_SUPPORT_URL,
  openExternalUrlFromClick,
} from '../../../utils/appLinks';
import { SettingsPage, SettingsSection } from '../../../components/settings-layout';
import { BUNDLED_WHATS_NEW } from '../../whats-new/bundledNotes';
import { WhatsNewItems, WhatsNewReleaseLink } from '../../whats-new/WhatsNewCard';
import { whatsNewReleaseUrl } from '../../whats-new/whatsNewNotes';

/**
 * The same notes as the card after an update, for this version, at any
 * time. Without notes for this version, the release page still has them.
 */
function WhatsNewSection() {
  const notes = BUNDLED_WHATS_NEW ?? {
    version: APP_VERSION,
    headline: '',
    items: [],
    releaseUrl: whatsNewReleaseUrl(APP_VERSION),
  };
  const summary = notes.headline ? `${notes.version}: ${notes.headline}` : notes.version;
  return (
    <SettingsSection title="What's new">
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="300"
      >
        <Text size="T300" priority="400" data-whats-new-summary="">
          {summary}
        </Text>
        {notes.items.length > 0 && <WhatsNewItems notes={notes} />}
        <WhatsNewReleaseLink notes={notes} />
      </SequenceCard>
    </SettingsSection>
  );
}

function ExternalCreditLink({ href, children }: { href: string; children: React.ReactNode }) {
  return (
    <a
      href={href}
      onClick={(evt) => openExternalUrlFromClick(evt, href)}
      rel="noreferrer noopener"
      target="_blank"
    >
      {children}
    </a>
  );
}

type AboutProps = {
  requestClose: () => void;
};
export function About({ requestClose }: AboutProps) {
  return (
    <SettingsPage title="About" requestClose={requestClose}>
      <Box
        direction="Column"
        alignItems="Center"
        gap="400"
        style={{ textAlign: 'center', paddingBlock: config.space.S400 }}
      >
        <SynaraMark size={88} decorative />
        <Box direction="Column" alignItems="Center" gap="300">
          <Box direction="Column" alignItems="Center" gap="100">
            <Text size="H3">Synara</Text>
            <Text size="T300" priority="300">
              Version {APP_VERSION}
            </Text>
          </Box>

          <Box gap="200" wrap="Wrap" justifyContent="Center">
            <Button
              as="a"
              className={SettingsQuietControl}
              href={SYNARA_SOURCE_CODE_URL}
              onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_SOURCE_CODE_URL)}
              rel="noreferrer noopener"
              target="_blank"
              variant="Secondary"
              fill="None"
              size="300"
              radii="300"
              before={<Icon src={Icons.Code} size="100" filled />}
            >
              <Text size="B300">Source code</Text>
            </Button>
            <Button
              as="a"
              className={SettingsQuietControl}
              href={SYNARA_PROJECT_URL}
              onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_PROJECT_URL)}
              rel="noreferrer noopener"
              target="_blank"
              variant="Secondary"
              fill="None"
              size="300"
              radii="300"
              before={<Icon src={Icons.Info} size="100" />}
            >
              <Text size="B300">Project</Text>
            </Button>
            <Button
              as="a"
              className={SettingsQuietControl}
              href={SYNARA_PRIVACY_URL}
              onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_PRIVACY_URL)}
              rel="noreferrer noopener"
              target="_blank"
              variant="Secondary"
              fill="None"
              size="300"
              radii="300"
              before={<Icon src={Icons.Shield} size="100" />}
            >
              <Text size="B300">Privacy policy</Text>
            </Button>
            <Button
              as="a"
              className={SettingsQuietControl}
              href={SYNARA_SUPPORT_URL}
              onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_SUPPORT_URL)}
              rel="noreferrer noopener"
              target="_blank"
              variant="Primary"
              fill="Soft"
              size="300"
              radii="300"
              before={<Icon src={Icons.Heart} size="100" filled />}
            >
              <Text size="B300">Support this project</Text>
            </Button>
          </Box>
          <Box gap="300" wrap="Wrap" justifyContent="Center" alignItems="Center">
            <Text size="T200" priority="300">
              Also on
            </Text>
            <Text size="T200">
              <a
                href={SYNARA_KOFI_URL}
                onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_KOFI_URL)}
                rel="noreferrer noopener"
                target="_blank"
              >
                Ko-fi
              </a>
            </Text>
            <Text size="T200">
              <a
                href={SYNARA_BUYMEACOFFEE_URL}
                onClick={(evt) => openExternalUrlFromClick(evt, SYNARA_BUYMEACOFFEE_URL)}
                rel="noreferrer noopener"
                target="_blank"
              >
                Buy Me a Coffee
              </a>
            </Text>
          </Box>
        </Box>
      </Box>
      <WhatsNewSection />
      <SettingsSection title="Credits">
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="400"
        >
          <Box
            as="ul"
            direction="Column"
            gap="200"
            style={{
              margin: 0,
              paddingLeft: config.space.S400,
            }}
          >
            <li>
              <Text size="T300">
                Synara is © 2026 Whyland Creative LLC and licensed under{' '}
                <ExternalCreditLink href={`${SYNARA_SOURCE_CODE_URL}/blob/main/LICENSE`}>
                  AGPL-3.0-only
                </ExternalCreditLink>
                , without warranty. Portions of the desktop UI derive from{' '}
                <ExternalCreditLink href="https://github.com/cinnyapp/cinny">
                  Cinny
                </ExternalCreditLink>
                ; see{' '}
                <ExternalCreditLink href={`${SYNARA_SOURCE_CODE_URL}/blob/main/NOTICE`}>
                  NOTICE
                </ExternalCreditLink>{' '}
                for full attribution.
              </Text>
            </li>
            <li>
              <Text size="T300">
                The{' '}
                <ExternalCreditLink href="https://github.com/matrix-org/matrix-rust-sdk">
                  Matrix Rust SDK
                </ExternalCreditLink>{' '}
                is ©{' '}
                <ExternalCreditLink href="https://matrix.org/foundation">
                  The Matrix.org Foundation C.I.C
                </ExternalCreditLink>{' '}
                and contributors, used under the terms of{' '}
                <ExternalCreditLink href="https://www.apache.org/licenses/LICENSE-2.0">
                  Apache 2.0
                </ExternalCreditLink>{' '}
                or{' '}
                <ExternalCreditLink href="https://opensource.org/license/mit">
                  MIT
                </ExternalCreditLink>
                .
              </Text>
            </li>
            <li>
              <Text size="T300">
                <ExternalCreditLink href="https://github.com/cinnyapp/folds">
                  folds
                </ExternalCreditLink>{' '}
                is © the Cinny authors, used under the terms of{' '}
                <ExternalCreditLink href="https://www.apache.org/licenses/LICENSE-2.0">
                  Apache 2.0
                </ExternalCreditLink>
                .
              </Text>
            </li>
            <li>
              <Text size="T300">
                The <ExternalCreditLink href="https://rsms.me/inter/">Inter</ExternalCreditLink>{' '}
                typeface is © 2016 The Inter Project Authors, used under the{' '}
                <ExternalCreditLink href="https://openfontlicense.org/">
                  SIL Open Font License 1.1
                </ExternalCreditLink>
                .
              </Text>
            </li>
            <li>
              <Text size="T300">
                The{' '}
                <ExternalCreditLink href="https://github.com/mozilla/twemoji-colr">
                  twemoji-colr
                </ExternalCreditLink>{' '}
                font is ©{' '}
                <ExternalCreditLink href="https://mozilla.org/">
                  Mozilla Foundation
                </ExternalCreditLink>{' '}
                used under the terms of{' '}
                <ExternalCreditLink href="https://www.apache.org/licenses/LICENSE-2.0">
                  Apache 2.0
                </ExternalCreditLink>
                .
              </Text>
            </li>
            <li>
              <Text size="T300">
                The{' '}
                <ExternalCreditLink href="https://twemoji.twitter.com">Twemoji</ExternalCreditLink>{' '}
                emoji art is ©{' '}
                <ExternalCreditLink href="https://twemoji.twitter.com">
                  Twitter, Inc and other contributors
                </ExternalCreditLink>{' '}
                used under the terms of{' '}
                <ExternalCreditLink href="https://creativecommons.org/licenses/by/4.0/">
                  CC-BY 4.0
                </ExternalCreditLink>
                .
              </Text>
            </li>
            <li>
              <Text size="T300">
                The{' '}
                <ExternalCreditLink href="https://material.io/design/sound/sound-resources.html">
                  Material sound resources
                </ExternalCreditLink>{' '}
                are © <ExternalCreditLink href="https://google.com">Google</ExternalCreditLink> used
                under the terms of{' '}
                <ExternalCreditLink href="https://creativecommons.org/licenses/by/4.0/">
                  CC-BY 4.0
                </ExternalCreditLink>
                .
              </Text>
            </li>
          </Box>
        </SequenceCard>
      </SettingsSection>
    </SettingsPage>
  );
}
