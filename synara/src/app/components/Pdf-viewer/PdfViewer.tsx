/* eslint-disable no-param-reassign */
/* eslint-disable jsx-a11y/no-noninteractive-element-interactions */
import React, { FormEventHandler, MouseEventHandler, useEffect, useRef, useState } from 'react';
import classNames from 'classnames';
import {
  Icon,
  Icons,
  as,
  Box,
  Button,
  Header,
  IconButton,
  Input,
  Menu,
  PopOut,
  RectCords,
  Scroll,
  Spinner,
  Text,
} from '../ui';
import { color, config } from '../../theme';
import FocusTrap from '../FocusTrap';
import FileSaver from 'file-saver';
import * as css from './PdfViewer.css';
import * as depthCss from '../../styles/Depth.css';
import { AsyncStatus } from '../../hooks/useAsyncCallback';
import { useZoom } from '../../hooks/useZoom';
import { usePdfPageLoader, usePdfDocumentLoader, usePdfJSLoader } from '../../plugins/pdfjs-dist';
import { stopPropagation } from '../../utils/keyboard';

export type PdfViewerProps = {
  name: string;
  src: string;
  requestClose: () => void;
};

export const PdfViewer = as<'div', PdfViewerProps>(
  ({ className, name, src, requestClose, ...props }, ref) => {
    const containerRef = useRef<HTMLDivElement>(null);
    const scrollRef = useRef<HTMLDivElement>(null);
    const { zoom, zoomIn, zoomOut, setZoom } = useZoom(0.2);

    const [pdfJSState, loadPdfJS] = usePdfJSLoader();
    const [docState, loadPdfDocument] = usePdfDocumentLoader(
      pdfJSState.status === AsyncStatus.Success ? pdfJSState.data : undefined,
      src
    );
    const [pageNo, setPageNo] = useState(1);
    const [pageState, loadPage] = usePdfPageLoader(
      docState.status === AsyncStatus.Success ? docState.data : undefined,
      pageNo,
      zoom
    );
    const isLoading =
      pdfJSState.status === AsyncStatus.Loading ||
      docState.status === AsyncStatus.Loading ||
      pageState.status === AsyncStatus.Loading;
    const isError =
      pdfJSState.status === AsyncStatus.Error ||
      docState.status === AsyncStatus.Error ||
      pageState.status === AsyncStatus.Error;
    const [jumpAnchor, setJumpAnchor] = useState<RectCords>();

    useEffect(() => {
      void loadPdfJS().catch(() => undefined);
    }, [loadPdfJS]);
    useEffect(() => {
      if (pdfJSState.status === AsyncStatus.Success) {
        void loadPdfDocument().catch(() => undefined);
      }
    }, [pdfJSState, loadPdfDocument]);

    useEffect(() => {
      if (
        docState.status === AsyncStatus.Success &&
        pageNo >= 1 &&
        pageNo <= docState.data.numPages
      ) {
        void loadPage().catch(() => undefined);
      }
    }, [docState, pageNo, loadPage]);
    useEffect(() => {
      if (pageState.status !== AsyncStatus.Success) return;
      const container = containerRef.current;
      if (!container) return;
      container.textContent = '';
      container.append(pageState.data);
      scrollRef.current?.scrollTo({ top: 0 });
    }, [pageState]);

    const handleDownload = () => {
      FileSaver.saveAs(src, name);
    };

    const handleJumpSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
      evt.preventDefault();
      if (docState.status !== AsyncStatus.Success) return;
      const jumpInput = evt.currentTarget.jumpInput as HTMLInputElement;
      if (!jumpInput) return;
      const jumpTo = parseInt(jumpInput.value, 10);
      setPageNo(Math.max(1, Math.min(docState.data.numPages, jumpTo)));
      setJumpAnchor(undefined);
    };

    const handlePrevPage = () => {
      setPageNo((n) => Math.max(n - 1, 1));
    };

    const handleNextPage = () => {
      if (docState.status !== AsyncStatus.Success) return;
      setPageNo((n) => Math.min(n + 1, docState.data.numPages));
    };

    const handleOpenJump: MouseEventHandler<HTMLButtonElement> = (evt) => {
      setJumpAnchor(evt.currentTarget.getBoundingClientRect());
    };

    return (
      <Box className={classNames(css.PdfViewer, className)} direction="Column" {...props} ref={ref}>
        <Header className={css.PdfViewerHeader} size="400">
          <Box grow="Yes" alignItems="Center" gap="200">
            <IconButton size="300" radii="300" onClick={requestClose} aria-label="Back">
              <Icon size="50" src={Icons.ArrowLeft} />
            </IconButton>
            <Text size="T300" truncate>
              {name}
            </Text>
          </Box>
          <Box shrink="No" alignItems="Center" gap="200">
            <IconButton
              variant={zoom < 1 ? 'Success' : 'SurfaceVariant'}
              outlined={zoom < 1}
              size="300"
              radii="Pill"
              onClick={zoomOut}
              aria-label="Zoom Out"
            >
              <Icon size="50" src={Icons.Minus} />
            </IconButton>
            <Button
              size="300"
              variant="Secondary"
              fill="Soft"
              outlined
              radii="300"
              onClick={() => setZoom(zoom === 1 ? 2 : 1)}
              aria-label={`Zoom ${Math.round(zoom * 100)}%`}
            >
              <Text size="B300" style={{ fontVariantNumeric: 'tabular-nums' }}>
                {Math.round(zoom * 100)}%
              </Text>
            </Button>
            <IconButton
              variant={zoom > 1 ? 'Success' : 'SurfaceVariant'}
              outlined={zoom > 1}
              size="300"
              radii="Pill"
              onClick={zoomIn}
              aria-label="Zoom In"
            >
              <Icon size="50" src={Icons.Plus} />
            </IconButton>
            <Button
              size="300"
              variant="Primary"
              fill="Solid"
              onClick={handleDownload}
              radii="300"
              before={<Icon size="50" src={Icons.Download} />}
            >
              <Text size="B300">Download</Text>
            </Button>
          </Box>
        </Header>
        <Box direction="Column" grow="Yes" alignItems="Center" justifyContent="Center" gap="200">
          {isLoading && <Spinner variant="Secondary" size="600" />}
          {isError && (
            <>
              <Box
                alignItems="Center"
                gap="100"
                role="alert"
                style={{ color: color.Critical.Main }}
              >
                <Icon src={Icons.Warning} size="100" />
                <Text>Failed to load PDF</Text>
              </Box>
              <Button
                variant="Primary"
                fill="Solid"
                size="300"
                radii="300"
                onClick={() => {
                  void loadPdfJS().catch(() => undefined);
                }}
              >
                <Text size="B300">Retry</Text>
              </Button>
            </>
          )}
          {!isLoading &&
            !isError &&
            docState.status === AsyncStatus.Success &&
            pageState.status === AsyncStatus.Success && (
              <Scroll
                ref={scrollRef}
                size="300"
                direction="Both"
                variant="Surface"
                visibility="Hover"
              >
                <Box>
                  <div className={css.PdfViewerContent} ref={containerRef} />
                </Box>
              </Scroll>
            )}
        </Box>
        {docState.status === AsyncStatus.Success && (
          <Header as="footer" className={css.PdfViewerFooter} size="400">
            <Button
              size="300"
              variant="Secondary"
              fill="Soft"
              outlined
              radii="300"
              before={<Icon size="50" src={Icons.ChevronLeft} />}
              onClick={handlePrevPage}
              disabled={pageNo <= 1}
              aria-disabled={pageNo <= 1}
            >
              <Text size="B300">Previous</Text>
            </Button>
            <Box grow="Yes" justifyContent="Center" alignItems="Center" gap="200">
              <PopOut
                anchor={jumpAnchor}
                align="Center"
                position="Top"
                content={
                  <FocusTrap
                    focusTrapOptions={{
                      initialFocus: false,
                      onDeactivate: () => setJumpAnchor(undefined),
                      clickOutsideDeactivates: true,
                      escapeDeactivates: stopPropagation,
                    }}
                  >
                    <Menu className={depthCss.floatingSurface} variant="Surface">
                      <Box
                        as="form"
                        onSubmit={handleJumpSubmit}
                        style={{ padding: config.space.S200 }}
                        direction="Column"
                        gap="200"
                      >
                        <Input
                          name="jumpInput"
                          size="300"
                          variant="Background"
                          defaultValue={pageNo}
                          min={1}
                          max={docState.data.numPages}
                          step={1}
                          outlined
                          type="number"
                          radii="300"
                          aria-label="Page Number"
                        />
                        <Button type="submit" size="300" variant="Primary" fill="Solid" radii="300">
                          <Text size="B300">Jump To Page</Text>
                        </Button>
                      </Box>
                    </Menu>
                  </FocusTrap>
                }
              >
                <Button
                  size="300"
                  onClick={handleOpenJump}
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  aria-haspopup="dialog"
                  aria-expanded={jumpAnchor !== undefined}
                >
                  <Text size="B300" style={{ fontVariantNumeric: 'tabular-nums' }}>
                    {`${pageNo}/${docState.data.numPages}`}
                  </Text>
                </Button>
              </PopOut>
            </Box>
            <Button
              size="300"
              variant="Primary"
              fill="Solid"
              radii="300"
              after={<Icon size="50" src={Icons.ChevronRight} />}
              onClick={handleNextPage}
              disabled={pageNo >= docState.data.numPages}
              aria-disabled={pageNo >= docState.data.numPages}
            >
              <Text size="B300">Next</Text>
            </Button>
          </Header>
        )}
      </Box>
    );
  }
);
