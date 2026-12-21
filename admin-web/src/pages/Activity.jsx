import { useState } from 'react';
import { api } from '../api.js';
import { dateTime, words } from '../format.js';
import { Badge, List, PageHeader, usePages } from '../ui.jsx';

export function Activity({ id }) {
  const [action, setAction] = useState('');
  const pages = usePages(api.listAudit, { targetUserId: id, action });
  return (
    <>
      <PageHeader title="Activity" back={id && `users/${id}`} />
      <form className="filters" onSubmit={(event) => { event.preventDefault(); setAction(new FormData(event.currentTarget).get('action').trim()); }}>
        <input name="action" type="search" placeholder="Action, for example admin_user_updated" aria-label="Filter by action" maxLength={64} />
        <button>Filter</button>
        {id && <a className="button secondary" href="#/activity">Show all users</a>}
      </form>
      <List pages={pages} empty="No activity recorded.">
        {(event) => (
          <li key={event.id}><div>
            <span className="grow">
              <strong>{words(event.action)}</strong>
              <small className="muted">{dateTime(event.occurredAt)}{event.targetUserId && !id && <> · <a href={`#/users/${event.targetUserId}`}>View user</a></>}</small>
              {event.reason && <small>{event.reason}</small>}
              {Object.entries(event.details ?? {}).map(([key, value]) => <small key={key} className="muted">{key}: {value}</small>)}
            </span>
            {event.outcome !== 'unknown' && <Badge>{words(event.outcome)}</Badge>}
          </div></li>
        )}
      </List>
    </>
  );
}
