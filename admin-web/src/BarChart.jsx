import { useId, useState } from 'react';
import { axisMaximum, day, number } from './format.js';

/** One daily series. Hover, touch or arrow keys read out a day; the table holds every value. */
export function BarChart({ title, unit, tone, days }) {
  const [selected, setSelected] = useState(null);
  const titleId = useId();
  const maximum = axisMaximum(days.map(({ value }) => value));
  const total = days.reduce((sum, { value }) => sum + value, 0);
  const move = (event) => {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
    if (!step) return;
    event.preventDefault();
    setSelected((current) => Math.min(days.length - 1, Math.max(0, (current ?? (step > 0 ? -1 : days.length)) + step)));
  };
  const readout = selected === null ? null : days[selected];
  return (
    <section className="card chart" aria-labelledby={titleId}>
      <header>
        <h2 id={titleId}>{title}</h2>
        <p className="muted" aria-live="polite">
          {readout ? <><strong>{number(readout.value)}</strong> on {day(readout.date)}</> : <><strong>{number(total)}</strong> in the last {days.length} days</>}
        </p>
      </header>
      <div className="plot" role="group" tabIndex={0} aria-label={`${title}, bar chart. Use the arrow keys to read each day.`}
        onKeyDown={move} onBlur={() => setSelected(null)} onPointerLeave={() => setSelected(null)}>
        <div className="axis" aria-hidden="true">{[maximum, maximum / 2, 0].map((tick) => <span key={tick}>{number(tick)}</span>)}</div>
        <div className={`bars ${tone}`} aria-hidden="true">
          {days.map(({ date, value }, index) => (
            <div key={date} className={index === selected ? 'slot selected' : 'slot'}
              onPointerEnter={() => setSelected(index)} onPointerDown={() => setSelected(index)}>
              {value > 0 && <span style={{ height: `max(2px, ${(value / maximum) * 100}%)` }} />}
            </div>
          ))}
        </div>
        <div className="dates" aria-hidden="true">
          {[0, Math.floor(days.length / 2), days.length - 1].map((index) => <span key={index}>{day(days[index].date)}</span>)}
        </div>
      </div>
      <details>
        <summary>Show as table</summary>
        <div className="table-scroll"><table>
          <thead><tr><th>Day</th><th>{unit}</th></tr></thead>
          <tbody>{days.toReversed().map(({ date, value }) => <tr key={date}><td>{day(date)}</td><td>{number(value)}</td></tr>)}</tbody>
        </table></div>
      </details>
    </section>
  );
}
