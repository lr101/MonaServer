import { useState } from 'react';
import { api } from '../api.js';
import { dateTime, words } from '../format.js';
import { ActionResult, Badge, Facts, Field, List, Loaded, PageHeader, useAction, useLoad, usePages } from '../ui.jsx';

const statuses = { open: 'Open', resolved: 'Resolved', dismissed: 'Dismissed' };

export function Reports() {
  const [filters, setFilters] = useState({ status: 'open', search: '' });
  const pages = usePages(api.listReports, filters);
  const submit = (event) => {
    event.preventDefault();
    setFilters(Object.fromEntries(new FormData(event.currentTarget)));
  };
  return (
    <>
      <PageHeader title="Reports" />
      <form className="filters" onSubmit={submit}>
        <input name="search" type="search" placeholder="Search reports" aria-label="Search reports" maxLength={64} />
        <select name="status" aria-label="Status" defaultValue="open" onChange={(event) => event.target.form.requestSubmit()}>
          <option value="">Any status</option>
          {Object.entries(statuses).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
        </select>
        <button>Search</button>
      </form>
      <List pages={pages} empty="No reports match.">
        {(report) => (
          <li key={report.id}><a href={`#/reports/${report.id}`}>
            <span className="grow"><strong className="clamp">{report.text}</strong><small className="muted">{report.reporterUsername ?? 'Unknown reporter'} · {dateTime(report.createdAt)}</small></span>
            <Badge tone={report.status === 'open' ? 'warning' : 'neutral'}>{statuses[report.status]}</Badge>
          </a></li>
        )}
      </List>
    </>
  );
}

export function ReportDetail({ id }) {
  const report = useLoad(() => api.getReport(id), [id]);
  return (
    <>
      <PageHeader title="Report" back="reports" />
      <Loaded state={report}>{(data) => <Report report={data} onChange={report.setData} />}</Loaded>
    </>
  );
}

function Report({ report, onChange }) {
  const { target } = report;
  const action = useAction();
  const [note, setNote] = useState('');
  const notes = usePages((filters) => api.listNotes(report.id, filters), {});
  const act = async (operation, notice) => {
    const done = await action.run(operation, notice);
    if (!done) return;
    setNote('');
    onChange(await api.getReport(report.id).catch(() => report));
    notes.reload();
  };
  const setStatus = (status) => act(
    () => api.updateReport(report.id, { expectedRevision: report.revision, status, ...(note.trim() ? { note: note.trim() } : {}) }),
    `Report ${status === 'open' ? 'reopened' : status}.`,
  );
  return (
    <div className="stack">
      <ActionResult action={action} />
      <section className="card stack">
        <div><Badge tone={report.status === 'open' ? 'warning' : 'neutral'}>{statuses[report.status]}</Badge></div>
        <p className="long-text">{report.text}</p>
        {report.legacyMessage && <p className="long-text muted">{report.legacyMessage}</p>}
        <Facts items={[
          ['Reported by', report.reporterUsername ? <a href={`#/users/${report.reporterUserId}`}>{report.reporterUsername}</a> : 'Deleted user'],
          ['About', target?.userId && <><a href={`#/users/${target.userId}`}>{target.username ?? target.userId}</a>{target.deleted && ' (deleted)'}</>],
          ['Received', dateTime(report.createdAt)],
          ['Updated', dateTime(report.updatedAt)],
        ]} />
      </section>
      <section className="card stack">
        <h2>Review</h2>
        <Field label="Note (optional when closing)"><textarea rows={3} maxLength={2000} value={note} onChange={(event) => setNote(event.target.value)} /></Field>
        <div className="actions">
          {report.status === 'open' ? (
            <>
              <button disabled={action.busy} onClick={() => setStatus('resolved')}>Resolve</button>
              <button className="secondary" disabled={action.busy} onClick={() => setStatus('dismissed')}>Dismiss</button>
            </>
          ) : <button disabled={action.busy} onClick={() => setStatus('open')}>Reopen</button>}
          <button className="secondary" disabled={action.busy || !note.trim()} onClick={() => act(() => api.addNote(report.id, note.trim()), 'Note added.')}>Only add note</button>
        </div>
      </section>
      <section>
        <h2>Notes</h2>
        <List pages={notes} empty="No notes yet.">
          {(item) => <li key={item.id}><div><span className="grow"><span className="long-text">{item.text}</span><small className="muted">{dateTime(item.createdAt)}</small></span></div></li>}
        </List>
      </section>
    </div>
  );
}
