import { api } from '../api.js';
import { BarChart } from '../BarChart.jsx';
import { dateTime, number, percent } from '../format.js';
import { Loaded, PageHeader, useLoad } from '../ui.jsx';

export function Dashboard() {
  const metrics = useLoad(api.metrics, []);
  return (
    <>
      <PageHeader title="Dashboard">
        <button className="secondary" onClick={metrics.reload} disabled={metrics.loading}>{metrics.loading ? 'Refreshing…' : 'Refresh'}</button>
      </PageHeader>
      <Loaded state={metrics}>{(data) => <Metrics data={data} />}</Loaded>
    </>
  );
}

function Metrics({ data }) {
  return (
    <div className="stack">
      <section className="tiles" aria-label="Key metrics">
        <Growth label="Users" total={data.totalUsers} added={data.newUsers} previous={data.newUsersPrevious} href="#/users" />
        <Growth label="Pins" total={data.totalPins} added={data.newPins} previous={data.newPinsPrevious} />
        <Growth label="Photos" total={data.totalPhotos} added={data.newPhotos} previous={data.newPhotosPrevious} />
        <Growth label="Groups" total={data.totalGroups} added={data.newGroups} previous={data.newGroupsPrevious} />
        <Growth label="Likes" total={data.totalLikes} added={data.newLikes} previous={data.newLikesPrevious} />
        <Tile label="Open reports" value={data.openReports} href="#/reports" note={data.openReports ? 'Waiting for review' : 'Nothing to review'} />
      </section>
      <div className="columns">
        <BarChart title="New users per day" unit="New users" tone="blue" days={data.daily.map(({ date, newUsers }) => ({ date, value: newUsers }))} />
        <BarChart title="New pins per day" unit="New pins" tone="orange" days={data.daily.map(({ date, newPins }) => ({ date, value: newPins }))} />
      </div>
      <div className="columns">
        <section className="card">
          <h2>Active users</h2>
          <dl className="split">
            <Count label="24 hours" value={data.dailyActiveUsers} />
            <Count label="7 days" value={data.weeklyActiveUsers} />
            <Count label="30 days" value={data.monthlyActiveUsers} />
          </dl>
          <p className="muted">{percent(data.monthlyActiveUsers, data.totalUsers)} of users were active in the last 30 days. {percent(data.verifiedUsers, data.totalUsers)} have a verified email.</p>
        </section>
        <section className="card">
          <h2>Emails, last 7 days</h2>
          <dl className="split">
            <Count label="Sent" value={data.emailsSent} />
            <Count label="Waiting" value={data.emailsPending} />
            <Count label="Failed" value={data.emailsFailed} />
          </dl>
          <p className="muted">“Sent” means the mail server accepted the email.</p>
        </section>
      </div>
      <p className="muted">Updated {dateTime(data.generatedAt)}. Days are in UTC.</p>
    </div>
  );
}

const Count = ({ label, value }) => <div><dt>{label}</dt><dd>{number(value)}</dd></div>;

function Growth({ added, previous, ...tile }) {
  const change = added - previous;
  const comparison = change === 0 ? 'same as the 7 days before' : `${number(Math.abs(change))} ${change > 0 ? 'more' : 'fewer'} than the 7 days before`;
  return <Tile {...tile} value={tile.total} delta={`${change > 0 ? '▲' : change < 0 ? '▼' : '•'} ${number(added)} new in 7 days`} note={comparison} direction={Math.sign(change)} />;
}

function Tile({ label, value, delta, note, direction, href }) {
  const content = (
    <>
      <span className="tile-label">{label}</span>
      <strong>{number(value)}</strong>
      {delta && <span className={direction > 0 ? 'up' : ''}>{delta}</span>}
      <span className="muted">{note}</span>
    </>
  );
  return href ? <a className="card tile" href={href}>{content}</a> : <div className="card tile">{content}</div>;
}
