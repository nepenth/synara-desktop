import { Box, Button, Spinner, Text, config } from 'folds';
import React from 'react';
import { Dialog } from '../components/modal-dialog';
import { InlineMessage } from '../components/inline-message';
import { SplashScreen } from '../components/splash-screen';

export function ConfigConfigLoading() {
  return (
    <SplashScreen>
      <Box grow="Yes" direction="Column" gap="400" alignItems="Center" justifyContent="Center">
        <Spinner variant="Secondary" size="600" />
        <Text>Heating up</Text>
      </Box>
    </SplashScreen>
  );
}

type ConfigConfigErrorProps = {
  error: unknown;
  retry: () => void;
  ignore: () => void;
};
export function ConfigConfigError({ error, retry, ignore }: ConfigConfigErrorProps) {
  return (
    <SplashScreen>
      <Box grow="Yes" direction="Column" gap="400" alignItems="Center" justifyContent="Center">
        <Dialog>
          <Box style={{ padding: config.space.S500 }} direction="Column" gap="400">
            <Box direction="Column" gap="200">
              <Text as="h2" size="H4">
                Failed to load client configuration file
              </Text>
              {typeof error === 'object' &&
                error &&
                'message' in error &&
                typeof error.message === 'string' && (
                  <InlineMessage tone="critical">{error.message}</InlineMessage>
                )}
            </Box>
            <Button variant="Primary" onClick={retry}>
              <Text as="span" size="B400">
                Retry
              </Text>
            </Button>
            <Button variant="Secondary" fill="Soft" outlined onClick={ignore}>
              <Text as="span" size="B400">
                Continue
              </Text>
            </Button>
          </Box>
        </Dialog>
      </Box>
    </SplashScreen>
  );
}
