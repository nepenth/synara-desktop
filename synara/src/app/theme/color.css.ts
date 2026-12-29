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

import { createThemeContract } from '@vanilla-extract/css';

export type MainColor = 'Primary' | 'Secondary' | 'Success' | 'Warning' | 'Critical';
export type ContainerColor =
  | 'Background'
  | 'Surface'
  | 'SurfaceVariant'
  | 'Primary'
  | 'Secondary'
  | 'Success'
  | 'Warning'
  | 'Critical';

export const color = createThemeContract({
  Background: {
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  Surface: {
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  SurfaceVariant: {
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  Primary: {
    Main: null,
    MainHover: null,
    MainActive: null,
    MainLine: null,
    OnMain: null,
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  Secondary: {
    Main: null,
    MainHover: null,
    MainActive: null,
    MainLine: null,
    OnMain: null,
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  Success: {
    Main: null,
    MainHover: null,
    MainActive: null,
    MainLine: null,
    OnMain: null,
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  Warning: {
    Main: null,
    MainHover: null,
    MainActive: null,
    MainLine: null,
    OnMain: null,
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  Critical: {
    Main: null,
    MainHover: null,
    MainActive: null,
    MainLine: null,
    OnMain: null,
    Container: null,
    ContainerHover: null,
    ContainerActive: null,
    ContainerLine: null,
    OnContainer: null,
  },
  Other: {
    FocusRing: null,
    Shadow: null,
    Overlay: null,
  },
});
