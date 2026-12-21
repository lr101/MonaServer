import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from 'react';

const subscribeToHash = (listener) => {
  window.addEventListener('hashchange', listener);
  return () => window.removeEventListener('hashchange', listener);
};

/** The hash route as [page, id]. */
export function useRoute() {
  const hash = useSyncExternalStore(subscribeToHash, () => window.location.hash);
  const [page = '', id = ''] = hash.replace(/^#\/?/, '').split('/');
  return [page, decodeURIComponent(id)];
}

export const go = (path) => { window.location.hash = `#/${path}`; };

/** Loads data when a dependency changes. Results of superseded loads are dropped. */
export function useLoad(load, dependencies) {
  const [state, setState] = useState({ data: null, error: null, loading: true });
  const latest = useRef(0);
  const reload = useCallback(async () => {
    const turn = ++latest.current;
    setState((previous) => ({ ...previous, error: null, loading: true }));
    try {
      const data = await load();
      if (turn === latest.current) setState({ data, error: null, loading: false });
    } catch (error) {
      if (turn === latest.current) setState((previous) => ({ ...previous, error, loading: false }));
    }
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, dependencies);
  useEffect(() => {
    reload();
    return () => { latest.current++; };
  }, [reload]);
  const setData = useCallback((data) => setState({ data, error: null, loading: false }), []);
  return { ...state, reload, setData };
}

/** A cursor-paged list that restarts when a filter changes. */
export function usePages(list, filters) {
  const key = JSON.stringify(filters);
  const first = useLoad(() => list(filters), [key]);
  const [more, setMore] = useState({ loading: false, error: null });
  const { data, setData } = first;
  const loadMore = async () => {
    setMore({ loading: true, error: null });
    try {
      const page = await list({ ...filters, cursor: data.nextCursor });
      setData({ items: [...data.items, ...page.items], nextCursor: page.nextCursor });
      setMore({ loading: false, error: null });
    } catch (error) {
      setMore({ loading: false, error });
    }
  };
  return { ...first, more, loadMore };
}

/** Runs one change at a time and keeps its result message. */
export function useAction() {
  const [state, setState] = useState({ busy: false, notice: null, error: null });
  const run = async (operation, notice) => {
    setState({ busy: true, notice: null, error: null });
    try {
      const result = await operation();
      setState({ busy: false, notice, error: null });
      return result;
    } catch (error) {
      setState({ busy: false, notice: null, error });
      return undefined;
    }
  };
  return { ...state, run };
}

export function ActionResult({ action }) {
  if (action.error) return <Alert>{action.error.message}</Alert>;
  return action.notice ? <p className="notice" role="status">{action.notice}</p> : null;
}

export const Alert = ({ children }) => <p className="alert" role="alert">{children}</p>;

export function Loaded({ state, children }) {
  if (state.error) {
    return <div className="stack"><Alert>{state.error.message}</Alert><div><button className="secondary" onClick={state.reload}>Try again</button></div></div>;
  }
  if (!state.data) return <p className="muted" role="status">Loading…</p>;
  return children(state.data);
}

export function List({ pages, empty, children }) {
  return (
    <Loaded state={pages}>
      {({ items, nextCursor }) => (
        <>
          {items.length ? <ul className="list" aria-busy={pages.loading}>{items.map(children)}</ul> : <p className="muted">{empty}</p>}
          {pages.more.error && <Alert>{pages.more.error.message}</Alert>}
          {nextCursor && <button className="secondary" onClick={pages.loadMore} disabled={pages.more.loading}>{pages.more.loading ? 'Loading…' : 'Load more'}</button>}
        </>
      )}
    </Loaded>
  );
}

export function PageHeader({ title, back, children }) {
  useEffect(() => { document.title = `${title} · MonaServer Admin`; }, [title]);
  return (
    <header className="page-header">
      {back && <a className="back" href={`#/${back}`}>‹ Back</a>}
      <h1>{title}</h1>
      {children && <div className="actions">{children}</div>}
    </header>
  );
}

export const Badge = ({ tone = 'neutral', children }) => <span className={`badge ${tone}`}>{children}</span>;

export const Field = ({ label, hint, children }) => (
  <label className="field"><span>{label}</span>{children}{hint && <small className="muted">{hint}</small>}</label>
);

export const Toggle = ({ label, checked, onChange }) => (
  <label className="toggle"><input type="checkbox" checked={checked} onChange={(event) => onChange(event.target.checked)} /><span>{label}</span></label>
);

export function Facts({ items }) {
  return (
    <dl className="facts">
      {items.filter(([, value]) => value !== undefined && value !== null && value !== '').map(([label, value]) => (
        <div key={label}><dt>{label}</dt><dd>{value}</dd></div>
      ))}
    </dl>
  );
}
