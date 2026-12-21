import { useState } from 'react';
import { api } from '../api.js';
import { date, dateTime, words } from '../format.js';
import { ActionResult, Badge, Facts, Field, List, Loaded, PageHeader, Toggle, useAction, useLoad, usePages } from '../ui.jsx';
import { canReceiveLoginLink, formValues, isRestricted, securityStates, signsOut, userUpdate } from '../user-update.js';

export function Users() {
  const [filters, setFilters] = useState({});
  const pages = usePages(api.listUsers, filters);
  const submit = (event) => {
    event.preventDefault();
    setFilters(Object.fromEntries(new FormData(event.currentTarget)));
  };
  return (
    <>
      <PageHeader title="Users" />
      <form className="filters" onSubmit={submit}>
        <input name="search" type="search" placeholder="Username or email" aria-label="Search users" maxLength={64} />
        <select name="verifiedEmail" aria-label="Email status" onChange={(event) => event.target.form.requestSubmit()}>
          <option value="">Any email</option><option value="true">Verified email</option><option value="false">Unverified email</option>
        </select>
        <select name="securityStatus" aria-label="Security status" onChange={(event) => event.target.form.requestSubmit()}>
          <option value="">Any status</option>
          {Object.entries(securityStates).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
        </select>
        <button>Search</button>
      </form>
      <List pages={pages} empty="No users match.">
        {(user) => (
          <li key={user.id}><a href={`#/users/${user.id}`}>
            <span className="grow"><strong>{user.username}</strong><small className="muted">{user.email ?? 'No email'} · joined {date(user.createdAt)}</small></span>
            <UserBadges user={user} />
          </a></li>
        )}
      </List>
    </>
  );
}

const UserBadges = ({ user }) => (
  <span className="badges">
    {user.isAdmin && <Badge>Moderator</Badge>}
    {user.email && !user.emailVerified && <Badge tone="warning">Unverified</Badge>}
    {user.securityState !== 'normal' && <Badge tone="critical">{securityStates[user.securityState] ?? words(user.securityState)}</Badge>}
    {isRestricted(user) && <Badge tone="warning">Password restricted</Badge>}
  </span>
);

export function UserDetail({ id }) {
  const user = useLoad(() => api.getUser(id), [id]);
  return (
    <>
      <PageHeader title={user.data?.username ?? 'User'} back="users" />
      <Loaded state={user}>{(data) => <User user={data} onChange={user.setData} onReload={user.reload} />}</Loaded>
    </>
  );
}

function User({ user, onChange, onReload }) {
  const action = useAction();
  const confirmed = async (question, operation, notice) => {
    if (!window.confirm(question)) return;
    const updated = await action.run(operation, notice);
    if (updated) onChange(updated);
  };
  return (
    <div className="stack">
      <ActionResult action={action} />
      <section className="card">
        <UserBadges user={user} />
        <Facts items={[
          ['Email', user.email ? `${user.email} (${user.emailVerified ? 'verified' : 'not verified'})` : 'None'],
          ['Joined', dateTime(user.createdAt)],
          ['Account', user.accountActivated ? 'Active' : 'Sign-up not finished'],
          ['Compromised', dateTime(user.compromisedAt)],
          ['Push devices', user.registeredDeviceCount],
          ['User ID', <code>{user.id}</code>],
        ]} />
        <div className="actions">
          <button disabled={action.busy || !canReceiveLoginLink(user)} onClick={() => confirmed(
            `Email ${user.email} a one-time sign-in link and code, valid for 24 hours?${user.emailVerified ? '' : ' This address is not verified.'}`,
            () => api.sendLoginLink(user.id), 'Sign-in email queued. The link is valid for 24 hours.')}>Email 24-hour sign-in link</button>
          <button className="secondary" disabled={action.busy || !user.email || !user.emailVerified} onClick={() => confirmed(
            `Email ${user.email} a password reset link? The current password keeps working until they finish.`,
            () => api.sendPasswordReset(user.id), 'Password reset email sent.')}>Email password reset</button>
          {user.email && !user.emailVerified && (
            <button className="secondary" disabled={action.busy} onClick={() => confirmed(
              `Mark ${user.email} as verified?`, () => api.verifyEmail(user.id), 'Email marked as verified.')}>Mark email as verified</button>
          )}
          <a className="button secondary" href={`#/activity/${user.id}`}>Activity</a>
        </div>
      </section>
      <EditUser key={`${user.authGeneration}-${JSON.stringify(formValues(user))}`} user={user} action={action} onChange={onChange} onReload={onReload} />
    </div>
  );
}

function EditUser({ user, action, onChange, onReload }) {
  const [values, setValues] = useState(() => formValues(user));
  const set = (field) => (value) => setValues((current) => ({ ...current, [field]: value }));
  const update = userUpdate(user, values);
  const save = async (event) => {
    event.preventDefault();
    if (signsOut(update) && !window.confirm(`Save changes to ${user.username}? They will be signed out on all devices.${update.email ? ' The new email address gets a confirmation link.' : ''}`)) return;
    const updated = await action.run(() => api.updateUser(user.id, update), 'User updated.');
    if (updated) onChange(updated);
    else window.scrollTo(0, 0);
  };
  return (
    <form className="card stack" onSubmit={save}>
      <h2>Edit user</h2>
      <div className="columns">
        <Field label="Username"><input value={values.username} onChange={(event) => set('username')(event.target.value)} required maxLength={255} pattern="[^@]+" title="A username cannot contain @" /></Field>
        <Field label="Email" hint={canReceiveLoginLink(user) || !user.email ? null : 'Can only change while the security status is normal.'}>
          <input type="email" value={values.email} onChange={(event) => set('email')(event.target.value)} maxLength={255} required={Boolean(user.email)} disabled={values.securityState !== 'normal'} />
        </Field>
        <Field label="Security status">
          <select value={values.securityState} onChange={(event) => set('securityState')(event.target.value)}>
            {isRestricted(user) && <option value="restricted">Normal, password restricted</option>}
            {Object.entries(securityStates).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
          </select>
        </Field>
      </div>
      <Toggle label="Receives general emails" checked={values.emailsAllowed} onChange={set('emailsAllowed')} />
      <Toggle label="Receives push notifications" checked={values.pushAllowed} onChange={set('pushAllowed')} />
      <Toggle label="Moderator in the app" checked={values.isAdmin} onChange={set('isAdmin')} />
      <div className="actions">
        <button disabled={!update || action.busy}>Save changes</button>
        <button type="button" className="secondary" onClick={onReload} disabled={action.busy}>Reload</button>
      </div>
    </form>
  );
}
