import { createTheme } from '@vanilla-extract/css';
import { color } from './app/theme';

export const synaraLightTheme = createTheme(color, {
  Background: {
    Container: '#E6EAF1',
    ContainerHover: '#DCE1EB',
    ContainerActive: '#D1D8E4',
    ContainerLine: '#C6CEDC',
    OnContainer: '#0B1220',
  },

  Surface: {
    Container: '#F1F4F9',
    ContainerHover: '#E7ECF4',
    ContainerActive: '#DDE4EF',
    ContainerLine: '#D1D9E6',
    OnContainer: '#0B1220',
  },

  SurfaceVariant: {
    Container: '#FFFFFF',
    ContainerHover: '#F5F7FB',
    ContainerActive: '#ECF0F7',
    ContainerLine: '#DEE4EE',
    OnContainer: '#0B1220',
  },

  Primary: {
    Main: '#2563EB',
    MainHover: '#1D4ED8',
    MainActive: '#1A45C2',
    MainLine: '#173EA8',
    OnMain: '#FFFFFF',
    Container: '#D4E2FC',
    ContainerHover: '#C5D8FA',
    ContainerActive: '#B5CDF8',
    ContainerLine: '#9DBDF5',
    OnContainer: '#10327A',
  },

  Secondary: {
    Main: '#0B1220',
    MainHover: '#192234',
    MainActive: '#263147',
    MainLine: '#38455E',
    OnMain: '#FFFFFF',
    Container: '#EDF1F7',
    ContainerHover: '#E2E8F1',
    ContainerActive: '#D6DFEC',
    ContainerLine: '#C8D2E1',
    OnContainer: '#0B1220',
  },

  Success: {
    Main: '#057A55',
    MainHover: '#046C4B',
    MainActive: '#046042',
    MainLine: '#03543A',
    OnMain: '#FFFFFF',
    Container: '#C8EAE0',
    ContainerHover: '#B9E3D7',
    ContainerActive: '#AADBCD',
    ContainerLine: '#95D0BF',
    OnContainer: '#034D35',
  },

  Warning: {
    Main: '#92400E',
    MainHover: '#82390C',
    MainActive: '#75330B',
    MainLine: '#682D09',
    OnMain: '#FFFFFF',
    Container: '#EFE0CE',
    ContainerHover: '#E8D4BC',
    ContainerActive: '#E0C7A8',
    ContainerLine: '#D4B48E',
    OnContainer: '#5C2708',
  },

  Critical: {
    Main: '#B91C1C',
    MainHover: '#A31818',
    MainActive: '#911515',
    MainLine: '#7F1212',
    OnMain: '#FFFFFF',
    Container: '#F4D4D4',
    ContainerHover: '#EFC6C6',
    ContainerActive: '#E9B7B7',
    ContainerLine: '#E0A1A1',
    OnContainer: '#731010',
  },

  Other: {
    // Matches the derived light ramp (utils/themeBase.ts): >= 3:1 on light surfaces.
    FocusRing: 'rgba(15, 17, 21, 0.55)',
    Shadow: 'rgba(15, 23, 42, 0.14)',
    Overlay: 'rgba(11, 18, 32, 0.44)',
  },
});

export const silverTheme = createTheme(color, {
  Background: {
    Container: '#DEDEDE',
    ContainerHover: '#D3D3D3',
    ContainerActive: '#C7C7C7',
    ContainerLine: '#BBBBBB',
    OnContainer: '#000000',
  },

  Surface: {
    Container: '#EAEAEA',
    ContainerHover: '#DEDEDE',
    ContainerActive: '#D3D3D3',
    ContainerLine: '#C7C7C7',
    OnContainer: '#000000',
  },

  SurfaceVariant: {
    Container: '#DEDEDE',
    ContainerHover: '#D3D3D3',
    ContainerActive: '#C7C7C7',
    ContainerLine: '#BBBBBB',
    OnContainer: '#000000',
  },

  Primary: {
    Main: '#2563EB',
    MainHover: '#1D4ED8',
    MainActive: '#1A45C2',
    MainLine: '#173EA8',
    OnMain: '#FFFFFF',
    Container: '#D4E2FC',
    ContainerHover: '#C5D8FA',
    ContainerActive: '#B5CDF8',
    ContainerLine: '#9DBDF5',
    OnContainer: '#10327A',
  },

  Secondary: {
    Main: '#000000',
    MainHover: '#171717',
    MainActive: '#232323',
    MainLine: '#2F2F2F',
    OnMain: '#EAEAEA',
    Container: '#C7C7C7',
    ContainerHover: '#BBBBBB',
    ContainerActive: '#AFAFAF',
    ContainerLine: '#A4A4A4',
    OnContainer: '#0C0C0C',
  },

  Success: {
    Main: '#057A55',
    MainHover: '#046C4B',
    MainActive: '#046042',
    MainLine: '#03543A',
    OnMain: '#FFFFFF',
    Container: '#C8EAE0',
    ContainerHover: '#B9E3D7',
    ContainerActive: '#AADBCD',
    ContainerLine: '#95D0BF',
    OnContainer: '#034D35',
  },

  Warning: {
    Main: '#92400E',
    MainHover: '#82390C',
    MainActive: '#75330B',
    MainLine: '#682D09',
    OnMain: '#FFFFFF',
    Container: '#EFE0CE',
    ContainerHover: '#E8D4BC',
    ContainerActive: '#E0C7A8',
    ContainerLine: '#D4B48E',
    OnContainer: '#5C2708',
  },

  Critical: {
    Main: '#B91C1C',
    MainHover: '#A31818',
    MainActive: '#911515',
    MainLine: '#7F1212',
    OnMain: '#FFFFFF',
    Container: '#F4D4D4',
    ContainerHover: '#EFC6C6',
    ContainerActive: '#E9B7B7',
    ContainerLine: '#E0A1A1',
    OnContainer: '#731010',
  },

  Other: {
    FocusRing: 'rgba(0 0 0 / 50%)',
    Shadow: 'rgba(0 0 0 / 18%)',
    Overlay: 'rgba(0 0 0 / 48%)',
  },
});

const darkThemeData = {
  Background: {
    Container: '#090B10',
    ContainerHover: '#121620',
    ContainerActive: '#171C28',
    ContainerLine: '#212736',
    OnContainer: '#F2F5FA',
  },

  Surface: {
    Container: '#0E1118',
    ContainerHover: '#161B26',
    ContainerActive: '#1C2230',
    ContainerLine: '#252C3C',
    OnContainer: '#F2F5FA',
  },

  SurfaceVariant: {
    Container: '#12161F',
    ContainerHover: '#1A202D',
    ContainerActive: '#212838',
    ContainerLine: '#2B3345',
    OnContainer: '#F2F5FA',
  },

  Primary: {
    Main: '#5A9BFF',
    MainHover: '#488BF5',
    MainActive: '#3B7EE8',
    MainLine: '#3171D9',
    OnMain: '#07152E',
    Container: '#182B4A',
    ContainerHover: '#1E355A',
    ContainerActive: '#243F6A',
    ContainerLine: '#2C4D80',
    OnContainer: '#EAF3FF',
  },

  Secondary: {
    Main: '#F2F5FA',
    MainHover: '#DCE2EC',
    MainActive: '#C6CFDE',
    MainLine: '#9FAAC0',
    OnMain: '#090B10',
    Container: '#161B26',
    ContainerHover: '#1D2332',
    ContainerActive: '#242B3D',
    ContainerLine: '#2F384D',
    OnContainer: '#F2F5FA',
  },

  Success: {
    Main: '#34D399',
    MainHover: '#2AC48C',
    MainActive: '#23B580',
    MainLine: '#1CA573',
    OnMain: '#05261A',
    Container: '#10382A',
    ContainerHover: '#144434',
    ContainerActive: '#18503E',
    ContainerLine: '#1E614C',
    OnContainer: '#D1FAE5',
  },

  Warning: {
    Main: '#F5BE58',
    MainHover: '#EEB244',
    MainActive: '#E5A633',
    MainLine: '#D99926',
    OnMain: '#2E1E04',
    Container: '#402D10',
    ContainerHover: '#4D3613',
    ContainerActive: '#5A3F17',
    ContainerLine: '#6E4E1E',
    OnContainer: '#FEF3C7',
  },

  Critical: {
    Main: '#F87171',
    MainHover: '#F15E5E',
    MainActive: '#E74E4E',
    MainLine: '#DC4141',
    OnMain: '#2D0909',
    Container: '#421619',
    ContainerHover: '#501B1E',
    ContainerActive: '#5E2024',
    ContainerLine: '#73292E',
    OnContainer: '#FEE2E2',
  },

  Other: {
    FocusRing: 'rgba(255, 255, 255, 0.48)',
    Shadow: 'rgba(0, 0, 0, 0.55)',
    Overlay: 'rgba(5, 7, 12, 0.74)',
  },
};

export const darkTheme = createTheme(color, darkThemeData);

export const butterTheme = createTheme(color, {
  ...darkThemeData,
  Background: {
    Container: '#12100E',
    ContainerHover: '#1C1916',
    ContainerActive: '#24201C',
    ContainerLine: '#312C26',
    OnContainer: '#F5F1EA',
  },

  Surface: {
    Container: '#181613',
    ContainerHover: '#221F1B',
    ContainerActive: '#2B2722',
    ContainerLine: '#38332C',
    OnContainer: '#F5F1EA',
  },

  SurfaceVariant: {
    Container: '#1D1B18',
    ContainerHover: '#272420',
    ContainerActive: '#312D28',
    ContainerLine: '#3F3A33',
    OnContainer: '#F5F1EA',
  },

  Secondary: {
    Main: '#F5F1EA',
    MainHover: '#DFD9CE',
    MainActive: '#CFC8BC',
    MainLine: '#B5AEA2',
    OnMain: '#12100E',
    Container: '#24211D',
    ContainerHover: '#2E2A25',
    ContainerActive: '#38332D',
    ContainerLine: '#474139',
    OnContainer: '#F5F1EA',
  },
});
