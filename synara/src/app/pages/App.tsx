import React, { useEffect, useMemo } from 'react';
import { Provider as JotaiProvider } from 'jotai';
import { RouterProvider } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { ReactQueryDevtools } from '@tanstack/react-query-devtools';

import { ClientConfigLoader } from '../components/ClientConfigLoader';
import { ClientConfig, ClientConfigProvider } from '../hooks/useClientConfig';
import { ConfigConfigError, ConfigConfigLoading } from './ConfigConfig';
import { createRouter } from './Router';
import { DesktopTitleBar } from '../features/desktop-titlebar/DesktopTitleBar';
import { ScreenSizeProvider, useScreenSize } from '../hooks/useScreenSize';
import { useCompositionEndTracking } from '../hooks/useComposingCheck';
import { useDesktopExternalLinkInterceptor } from '../utils/appLinks';
import { useMotionPolicy } from '../hooks/useMotionPolicy';
import { useTransientMotion } from '../hooks/useTransientMotion';
import { reportDesktopRenderingStarted } from '../utils/desktopRendering';
import { useNativeBeforeQuit } from '../utils/beforeQuit';
import { useNativeDesktopNavigate } from '../utils/desktopNavigate';
import { WhatsNewStartup } from '../features/whats-new/WhatsNewCard';
import { ToastHost } from '../components/toast';
import '../styles/FocusRing.css';
import '../styles/motion.css';
import {
  OverlayContainerProvider,
  PopOutContainerProvider,
  TooltipContainerProvider,
} from '../components/ui';

const queryClient = new QueryClient();

function AppRouter({ clientConfig }: { clientConfig: ClientConfig }) {
  const router = useMemo(() => createRouter(clientConfig), [clientConfig]);
  return <RouterProvider router={router} />;
}

function App() {
  const screenSize = useScreenSize();
  useCompositionEndTracking();
  useDesktopExternalLinkInterceptor();
  useMotionPolicy();
  useNativeBeforeQuit();
  useNativeDesktopNavigate();
  // The app shell is up: once it has drawn, the shell knows this start
  // worked and keeps the hardware acceleration mode for the next one.
  useEffect(() => reportDesktopRenderingStarted(), []);

  const portalContainer = document.getElementById('portalContainer') ?? undefined;
  useTransientMotion(portalContainer);

  return (
    <TooltipContainerProvider value={portalContainer}>
      <PopOutContainerProvider value={portalContainer}>
        <OverlayContainerProvider value={portalContainer}>
          <ScreenSizeProvider value={screenSize}>
            {/* One store for the title strip and the app, so the Tiling mode
                setting shows or hides the strip at once. */}
            <JotaiProvider>
              <DesktopTitleBar />
              <ToastHost />
              {/* Decides once per start whether to show "What's new"; before
                  sign-in, so a fresh install is recorded first. */}
              <WhatsNewStartup />
              <ClientConfigLoader
                fallback={() => <ConfigConfigLoading />}
                error={(err, retry, ignore) => (
                  <ConfigConfigError error={err} retry={retry} ignore={ignore} />
                )}
              >
                {(clientConfig) => (
                  <ClientConfigProvider value={clientConfig}>
                    <QueryClientProvider client={queryClient}>
                      <AppRouter clientConfig={clientConfig} />
                      <ReactQueryDevtools initialIsOpen={false} />
                    </QueryClientProvider>
                  </ClientConfigProvider>
                )}
              </ClientConfigLoader>
            </JotaiProvider>
          </ScreenSizeProvider>
        </OverlayContainerProvider>
      </PopOutContainerProvider>
    </TooltipContainerProvider>
  );
}

export default App;
