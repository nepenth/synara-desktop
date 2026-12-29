/*
Cinny Project
Copyright 2022-present Ajay Bura
SPDX-License-Identifier: Apache-2.0
https://cinny.in

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

import { createTheme } from '@vanilla-extract/css';
import { color } from './color.css';

export const [configClass, config] = createTheme({
  font: {
    Inter: "InterVariable, 'Inter', -apple-system, 'Segoe UI', 'Helvetica', 'Arial', sans-serif",
  },
  fontSize: {
    D400: '2.8125rem',
    H1: '2.1875rem',
    H2: '1.5625rem',
    H3: '1.25rem',
    H4: '1.125rem',
    H5: '1rem',
    H6: '0.875rem',
    T500: '1.0625rem',
    T400: '0.9375rem',
    T300: '0.875rem',
    T200: '0.75rem',
    B500: '1rem',
    B400: '0.875rem',
    B300: '0.75rem',
    L400: '0.75rem',
    O400: '0.75rem',
    C400: '0.75rem',
  },
  lineHeight: {
    D400: '3.25rem',
    H1: '2.5rem',
    H2: '1.875rem',
    H3: '1.625rem',
    H4: '1.5rem',
    H5: '1.375rem',
    H6: '1.125rem',
    T500: '1.5rem',
    T400: '1.375rem',
    T300: '1.25rem',
    T200: '1.125rem',
    B500: '1.25rem',
    B400: '1.125rem',
    B300: '1rem',
    L400: '1rem',
    O400: '1rem',
    C400: '1rem',
  },
  letterSpacing: {
    D400: '0',
    H1: '0',
    H2: '0',
    H3: '0',
    H4: '0',
    H5: '0',
    H6: '0',
    T500: '0',
    T400: '0',
    T300: '0',
    T200: '0',
    B500: '0',
    B400: '0',
    B300: '0',
    L400: '0',
    O400: '0',
    C400: '0',
  },
  fontWeight: {
    W100: '100',
    W200: '200',
    W300: '300',
    W400: '400',
    W500: '500',
    W600: '600',
    W700: '700',
    W800: '800',
    W900: '900',
  },
  space: {
    S0: '0',
    S100: '0.25rem',
    S200: '0.5rem',
    S300: '0.75rem',
    S400: '1rem',
    S500: '1.25rem',
    S600: '1.5rem',
    S700: '2rem',
  },
  radii: {
    R0: '0',
    R300: '0.25rem',
    R400: '0.5rem',
    R500: '0.75rem',
    Round: '50%',
    Pill: '9999px',
  },
  borderWidth: {
    B0: '0',
    B300: '1px',
    B400: '1.5px',
    B500: '2px',
    B600: '3px',
    B700: '4px',
  },
  zIndex: {
    Z100: '100',
    Z200: '200',
    Z300: '300',
    Z400: '400',
    Max: '9999',
  },
  shadow: {
    E100: `0px 1px 6px -2px ${color.Other.Shadow}`,
    E200: `0px 1px 12px -3px ${color.Other.Shadow}`,
    E300: `0px 2px 16px -4px ${color.Other.Shadow}`,
    E400: `0px 4px 26px -6px ${color.Other.Shadow}`,
  },
  size: {
    XInherit: '1em',
    X50: '1rem',
    X100: '1.125rem',
    X200: '1.25rem',
    X300: '1.375rem',
    X400: '1.5rem',
    X500: '1.75rem',
    X600: '2.25rem',
    DialogWidth: '23.75rem',
    ModalHeight300: '36.25rem',
    ModalHeight400: '42.75rem',
    ModalHeight500: '42.75rem',
    ModalWidth300: '28.75rem',
    ModalWidth400: '32.75rem',
    ModalWidth500: '50.125rem',
    ModalDrawerWidth: '13.875rem',
  },
  transition: {},
  opacity: {
    P500: '1',
    P400: '0.9',
    P300: '0.75',
    Placeholder: '0.5',
    Disabled: '0.38',
  },
});
