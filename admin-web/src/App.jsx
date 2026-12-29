import { useEffect, useSyncExternalStore } from 'react';
import { activeSend } from './campaign-send.js';
import { Dashboard } from './pages/Dashboard.jsx';
import { Users, UserDetail } from './pages/Users.jsx';
import { Emails, EmailDetail } from './pages/Emails.jsx';
import { Reports, ReportDetail } from './pages/Reports.jsx';
import { Activity } from './pages/Activity.jsx';
import { useRoute } from './ui.jsx';

const icons = {
  dashboard: 'M4 20V10M10 20V4M16 20v-8M22 20H2',
  users: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8ZM4 21a8 8 0 0 1 16 0',
  emails: 'M3 6h18v13H3zM3 7l9 7 9-7',
  reports: 'M5 21V4h13l-3 4.5L18 13H5',
  activity: 'M12 7v5l3 2M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z',
};
const pages = [
  { path: 'dashboard', label: 'Dashboard', list: Dashboard },
  { path: 'users', label: 'Users', list: Users, detail: UserDetail },
  { path: 'emails', label: 'Emails', list: Emails, detail: EmailDetail },
  { path: 'reports', label: 'Reports', list: Reports, detail: ReportDetail },
  { path: 'activity', label: 'Activity', list: Activity },
];

export function App() {
  const [path, id] = useRoute();
  const page = pages.find((candidate) => candidate.path === path) ?? pages[0];
  const Page = id && page.detail ? page.detail : page.list;
  useEffect(() => { window.scrollTo(0, 0); }, [path, id]);
  return (
    <div className="app">
      <nav aria-label="Main">
        <strong className="brand">MonaServer Admin</strong>
        {pages.map(({ path: target, label }) => (
          <a key={target} href={`#/${target}`} aria-current={target === page.path ? 'page' : undefined}>
            <svg viewBox="0 0 24 24" aria-hidden="true"><path d={icons[target]} /></svg>{label}
          </a>
        ))}
      </nav>
      <main>
        <SendStatus />
        <Page key={id} id={id} />
      </main>
    </div>
  );
}

function SendStatus() {
  const send = useSyncExternalStore(activeSend.subscribe, activeSend.get);
  const sending = Boolean(send);
  useEffect(() => {
    if (!sending) return undefined;
    const warn = (event) => event.preventDefault();
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [sending]);
  if (!send) return null;
  return (
    <a className="send-status" href={`#/emails/${send.campaignId}`}>
      Sending emails: {send.total - send.pendingIds.length} of {send.total}. Keep this tab open.
    </a>
  );
}
