export interface GuideGroup { id: string; label: string; pages: { path: string; label: string }[] }

export const groups: GuideGroup[] = [
  {
    id: 'macos', label: 'macOS', pages: [
      { path: '/guide/macos/install', label: 'Install' },
      { path: '/guide/macos/capture', label: 'Capture traffic' },
      { path: '/guide/macos/inspect', label: 'Inspect requests' },
      { path: '/guide/macos/change-traffic', label: 'Change traffic' },
      { path: '/guide/macos/keep-your-work', label: 'Keep your work' },
      { path: '/guide/macos/settings', label: 'Settings' },
    ],
  },
  {
    id: 'ios', label: 'iOS', pages: [
      { path: '/guide/ios/build-and-install', label: 'Build and install' },
      { path: '/guide/ios/capture', label: 'Set up and capture' },
      { path: '/guide/ios/inspect-and-change', label: 'Inspect and change' },
    ],
  },
  {
    id: 'android', label: 'Android', pages: [
      { path: '/guide/android/build-and-install', label: 'Build and install' },
      { path: '/guide/android/capture', label: 'Set up and capture' },
      { path: '/guide/android/inspect', label: 'Inspect traffic' },
      { path: '/guide/android/rules-and-settings', label: 'Rules and settings' },
    ],
  },
  {
    id: 'all', label: 'All platforms', pages: [
      { path: '/guide/certificates-and-privacy', label: 'Certificates and privacy' },
      { path: '/guide/troubleshooting', label: 'Troubleshooting' },
    ],
  },
]

export const platforms = groups.filter((g) => g.id !== 'all')

export const platformOf = (path: string) => platforms.find((g) => path.startsWith(`/guide/${g.id}/`))
