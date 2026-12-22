import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { api } from '../api.js';
import { activeSend, loadRecipients, newSend, randomId, remaining, restoreSend } from '../campaign-send.js';
import { dateTime, number, plural } from '../format.js';
import { newCampaign, preview, previewEmail, templateProblem, variables } from '../template.js';
import { ActionResult, Alert, Badge, Field, List, Loaded, PageHeader, Toggle, go, useAction, useLoad, usePages } from '../ui.jsx';

const statuses = { draft: ['Draft', 'neutral'], active: ['Ready to send', 'good'], archived: ['Archived', 'neutral'] };
const StatusBadge = ({ status }) => <Badge tone={statuses[status][1]}>{statuses[status][0]}</Badge>;

export function Emails() {
  const pages = usePages(api.listCampaigns, {});
  return (
    <>
      <PageHeader title="Emails"><a className="button" href="#/emails/new">New email</a></PageHeader>
      <p className="muted">Each email carries a personal sign-in link and code, valid for 24 hours.</p>
      <List pages={pages} empty="No emails yet.">
        {(campaign) => (
          <li key={campaign.id}><a href={`#/emails/${campaign.id}`}>
            <span className="grow"><strong>{campaign.name}</strong><small className="muted">{campaign.subject ?? campaign.title} · edited {dateTime(campaign.updatedAt)}</small></span>
            {campaign.channel === 'push' ? <Badge>Push, not sendable</Badge> : <StatusBadge status={campaign.status} />}
          </a></li>
        )}
      </List>
    </>
  );
}

export function EmailDetail({ id }) {
  return id === 'new' ? <NewEmail /> : <ExistingEmail id={id} />;
}

function NewEmail() {
  const action = useAction();
  return <><PageHeader title="New email" back="emails" /><ActionResult action={action} /><Editor campaign={newCampaign} action={action} /></>;
}

function ExistingEmail({ id }) {
  const campaign = useLoad(() => api.getCampaign(id), [id]);
  const action = useAction();
  return (
    <>
      <PageHeader title={campaign.data?.name ?? 'Email'} back="emails" />
      <ActionResult action={action} />
      <Loaded state={campaign}>
        {(data) => <Editor key={data.revision} campaign={data} action={action} onChange={campaign.setData} />}
      </Loaded>
    </>
  );
}

function Editor({ campaign, action, onChange }) {
  const send = useSyncExternalStore(activeSend.subscribe, activeSend.get);
  const [values, setValues] = useState({ name: campaign.name, subject: campaign.subject ?? '', body: campaign.body });
  const set = (field) => (value) => setValues((current) => ({ ...current, [field]: value }));
  const email = campaign.channel !== 'push';
  const sending = Boolean(send) && send.campaignId === campaign.id;
  const problem = templateProblem(values);
  const changed = ['name', 'subject', 'body'].some((field) => values[field] !== (campaign[field] ?? ''));
  const editable = email && campaign.status !== 'archived' && !sending;

  const save = async (status) => {
    const payload = { name: values.name, channel: 'email', subject: values.subject, body: values.body, status };
    const saved = await action.run(() => (campaign.id
      ? api.updateCampaign(campaign.id, { ...payload, expectedRevision: campaign.revision })
      : api.createCampaign(payload)), 'Saved.');
    if (!saved) return;
    if (onChange) onChange(saved);
    else go(`emails/${saved.id}`);
  };
  const archive = async () => {
    if (!window.confirm(`Archive “${campaign.name}”? Archived emails cannot be edited or sent.`)) return;
    const archived = await action.run(() => api.archiveCampaign(campaign.id, campaign.revision), 'Archived.');
    if (archived) onChange(archived);
  };
  const remove = async () => {
    if (!window.confirm(`Delete the draft “${campaign.name}”?`)) return;
    if (await action.run(() => api.deleteCampaign(campaign.id, campaign.revision).then(() => true))) go('emails');
  };

  return (
    <div className="stack">
      {campaign.id && email && campaign.status === 'active' && <Send campaign={campaign} blocked={changed ? 'Save your changes before sending.' : problem} />}
      <form className="card stack" onSubmit={(event) => { event.preventDefault(); save(problem ? 'draft' : 'active'); }}>
        {campaign.id && email && <div><StatusBadge status={campaign.status} /></div>}
        {!email && <p className="muted">This is an old push notification draft. Push campaigns were never sent from here; you can archive or delete it.</p>}
        <fieldset disabled={!editable || action.busy}>
          <Field label="Name (only shown here)"><input value={values.name} onChange={(event) => set('name')(event.target.value)} required maxLength={200} /></Field>
          {email && <TemplateField label="Subject" value={values.subject} onChange={set('subject')} variables={variables.filter(({ subject }) => subject)} />}
          <TemplateField label="Message" multiline value={values.body} onChange={set('body')} variables={email ? variables : []}
            hint={email && 'Leave a blank line between paragraphs. The code or link alone on a line becomes a highlighted code or a button.'} />
        </fieldset>
        {email && (
          <section className="preview" aria-label="Preview">
            <header>
              <small className="muted">Preview for a user named Alex</small>
              <strong>{preview(values.subject)}</strong>
            </header>
            <EmailFrame html={previewEmail(values)} />
          </section>
        )}
        {editable && problem && <p className="muted">Before it can be sent: {problem}</p>}
        <div className="actions">
          {editable && (
            <>
              <button disabled={Boolean(problem) || !values.name.trim() || action.busy || (campaign.status === 'active' && !changed)}>
                {campaign.status === 'active' ? 'Save changes' : 'Save and make ready to send'}
              </button>
              <button type="button" className="secondary" onClick={() => save('draft')} disabled={!values.name.trim() || !values.subject.trim() || !values.body.trim() || action.busy || (campaign.id && campaign.status === 'draft' && !changed)}>
                {campaign.status === 'active' ? 'Move back to draft' : 'Save draft'}
              </button>
            </>
          )}
          {campaign.id && campaign.status !== 'archived' && !sending && <button type="button" className="secondary" onClick={archive} disabled={action.busy}>Archive</button>}
          {campaign.id && campaign.status === 'draft' && <button type="button" className="danger" onClick={remove} disabled={action.busy}>Delete</button>}
        </div>
      </form>
    </div>
  );
}

/** Shows the email in its own document, so the admin styles do not affect it. */
function EmailFrame({ html }) {
  const frame = useRef(null);
  const [height, setHeight] = useState(480);
  const show = () => {
    const page = frame.current?.contentDocument;
    if (!page?.body) return;
    // Replacing the content avoids the flash of a reload on every keystroke.
    page.documentElement.innerHTML = html;
    setHeight(page.body.offsetHeight);
  };
  useLayoutEffect(show, [html]);
  useEffect(() => {
    const observer = new ResizeObserver(() => {
      const body = frame.current?.contentDocument?.body;
      if (body) setHeight(body.offsetHeight);
    });
    observer.observe(frame.current);
    return () => observer.disconnect();
  }, []);
  // The sandbox blocks scripts, forms and navigation out of the frame.
  return <iframe ref={frame} title="Email preview" sandbox="allow-same-origin" srcDoc="<!doctype html>" onLoad={show} style={{ height }} tabIndex={-1} />;
}

function TemplateField({ label, hint, multiline, value, onChange, variables: available }) {
  const input = useRef(null);
  const insert = (name) => {
    const { selectionStart, selectionEnd } = input.current;
    input.current.setRangeText(`{{${name}}}`, selectionStart, selectionEnd, 'end');
    input.current.focus();
    onChange(input.current.value);
  };
  const props = { ref: input, value, onChange: (event) => onChange(event.target.value), required: true };
  return (
    <div className="stack tight">
      <Field label={label} hint={hint}>{multiline ? <textarea rows={10} maxLength={10_000} {...props} /> : <input maxLength={200} {...props} />}</Field>
      {available.length > 0 && (
        <div className="chips" aria-label={`Insert into ${label.toLowerCase()}`}>
          {available.map(({ name, description }) => <button key={name} type="button" className="chip" title={description} onClick={() => insert(name)}>{`{{${name}}}`}</button>)}
        </div>
      )}
    </div>
  );
}

function Send({ campaign, blocked }) {
  const action = useAction();
  const running = useSyncExternalStore(activeSend.subscribe, activeSend.get);
  const recipients = useLoad(() => loadRecipients(), [campaign.id]);
  const [skipOptedOut, setSkipOptedOut] = useState(true);
  const [last, setLast] = useState(() => restoreSend(campaign));
  const sending = running?.campaignId === campaign.id;

  // A send keeps running while another page is open, so read its result back.
  useEffect(() => { if (!sending) setLast(restoreSend(campaign)); }, [sending, campaign]);

  const start = (send) => action.run(async () => {
    const { send: result, error } = await activeSend.start(send);
    if (error) throw new Error(`Sending stopped with ${plural(remaining(result).length, 'account')} left. ${error.message}`);
  });

  if (sending) return <section className="card stack"><h2>Sending</h2><Progress send={running} /><div><button className="secondary" onClick={activeSend.stop}>Stop</button></div></section>;
  return (
    <section className="card stack">
      <h2>Send</h2>
      <ActionResult action={action} />
      {last && <Progress send={last} />}
      {last && remaining(last).length > 0 && (
        <div className="stack tight">
          <p>The last send did not reach everyone. Resuming never emails anyone twice.</p>
          <div><button disabled={Boolean(blocked) || Boolean(running) || action.busy} onClick={() => start(last)}>Resume for {plural(remaining(last).length, 'account')}</button></div>
        </div>
      )}
      <Loaded state={recipients}>
        {(all) => {
          const optedOut = all.filter((recipient) => recipient.optedOut).length;
          const chosen = all.filter((recipient) => !skipOptedOut || !recipient.optedOut);
          const question = `Email “${campaign.subject}” with a personal 24-hour sign-in link to ${plural(chosen.length, 'account')}?${last ? ' People who already got this email will get it again.' : ''}`;
          return (
            <>
              {optedOut > 0 && <Toggle label={`Skip ${plural(optedOut, 'account')} that turned off general emails`} checked={skipOptedOut} onChange={setSkipOptedOut} />}
              <div className="actions">
                <button className={last && remaining(last).length ? 'secondary' : ''} disabled={Boolean(blocked) || Boolean(running) || action.busy || !chosen.length}
                  onClick={() => window.confirm(question) && start(newSend(campaign, chosen.map(({ id }) => id)))}>
                  {last ? 'Send again to' : 'Send to'} {plural(chosen.length, 'account')}
                </button>
              </div>
              <small className="muted">Goes to accounts with a verified email and no sign-in restriction.</small>
            </>
          );
        }}
      </Loaded>
      {blocked && <Alert>{blocked}</Alert>}
      {running && <p className="muted">Another email is being sent. Wait for it to finish.</p>}
      <TestSend campaign={campaign} disabled={Boolean(blocked) || action.busy} />
    </section>
  );
}

function TestSend({ campaign, disabled }) {
  const action = useAction();
  const submit = (event) => {
    event.preventDefault();
    const search = new FormData(event.currentTarget).get('recipient').trim();
    action.run(async () => {
      const { items } = await api.listUsers({ search, limit: 100 });
      const user = items.find(({ username, email }) => [username, email].some((value) => value?.toLowerCase() === search.toLowerCase()));
      if (!user) throw new Error(`No user has exactly the name or email “${search}”.`);
      await api.sendLoginLink(user.id, { campaignId: campaign.id, campaignRevision: campaign.revision, sendId: randomId() });
    }, `Test email queued for ${search}.`);
  };
  return (
    <details>
      <summary>Send a test to one user first</summary>
      <form className="filters" onSubmit={submit}>
        <input name="recipient" required maxLength={64} placeholder="Exact username or email" aria-label="Test recipient" autoCapitalize="none" />
        <button className="secondary" disabled={disabled || action.busy}>Send test</button>
      </form>
      <ActionResult action={action} />
    </details>
  );
}

function Progress({ send }) {
  const done = send.total - send.pendingIds.length;
  const parts = [`${number(send.queuedIds.length)} queued`];
  if (send.skippedIds.length) parts.push(`${number(send.skippedIds.length)} no longer eligible`);
  if (send.failedIds.length) parts.push(`${number(send.failedIds.length)} failed`);
  if (send.pendingIds.length) parts.push(`${number(send.pendingIds.length)} not sent yet`);
  return (
    <div className="stack tight">
      <progress max={send.total} value={done} aria-label="Send progress" />
      <p role="status">{parts.join(', ')} of {plural(send.total, 'account')}</p>
    </div>
  );
}
