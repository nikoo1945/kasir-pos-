import type { ReactNode } from 'react';

export const metadata = {
  title: 'Pedas 7K Express - Kasir POS',
  description: 'Kasir, inventaris, dan laporan penjualan Pedas 7K Express.',
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return <html lang="id"><body>{children}</body></html>;
}
