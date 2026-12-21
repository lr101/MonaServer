export class AdminError extends Error {
  constructor(status, message) {
    super(message);
    this.name = 'AdminError';
    this.status = status; // 0 when the server could not be reached
  }
}

const statusMessages = {
  0: 'The admin server could not be reached. Check your VPN connection.',
  400: 'The server rejected this input.',
  404: 'This record no longer exists.',
  409: 'This record changed or conflicts with another one. Reload it and try again.',
  410: 'This account cannot receive the email.',
  429: 'Too many requests. Wait a moment and try again.',
  503: 'This feature is not configured on the server.',
};

export async function request(path, { method = 'GET', body } = {}) {
  let response;
  let text;
  try {
    response = await fetch(`/api/v3/admin${path}`, {
      method,
      headers: { Accept: 'application/json', ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    text = await response.text();
  } catch {
    throw new AdminError(0, statusMessages[0]);
  }
  if (!response.ok) {
    throw new AdminError(response.status, statusMessages[response.status] ?? `The request failed (${response.status}).`);
  }
  return text ? JSON.parse(text) : null;
}

export function query(values) {
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(values)) {
    if (value !== undefined && value !== null && value !== '') params.set(key, value);
  }
  const text = params.toString();
  return text && `?${text}`;
}

const id = encodeURIComponent;
const post = (path, body) => request(path, { method: 'POST', body });

export const api = {
  metrics: () => request('/metrics'),

  listUsers: (filters = {}) => request(`/users${query({ limit: 25, ...filters })}`),
  getUser: (userId) => request(`/users/${id(userId)}`),
  updateUser: (userId, update) => request(`/users/${id(userId)}`, { method: 'PATCH', body: update }),
  verifyEmail: (userId) => post(`/users/${id(userId)}/verify-email`),
  sendPasswordReset: (userId) => post(`/users/${id(userId)}/password-reset`),
  sendLoginLink: (userId, campaign) => post(`/users/${id(userId)}/login-link`, campaign),

  listCampaigns: (filters = {}) => request(`/campaigns${query({ limit: 25, ...filters })}`),
  getCampaign: (campaignId) => request(`/campaigns/${id(campaignId)}`),
  createCampaign: (campaign) => post('/campaigns', campaign),
  updateCampaign: (campaignId, campaign) => request(`/campaigns/${id(campaignId)}`, { method: 'PATCH', body: campaign }),
  archiveCampaign: (campaignId, expectedRevision) => post(`/campaigns/${id(campaignId)}/archive`, { expectedRevision }),
  deleteCampaign: (campaignId, expectedRevision) => request(`/campaigns/${id(campaignId)}`, { method: 'DELETE', body: { expectedRevision } }),

  listReports: (filters = {}) => request(`/reports${query({ limit: 25, ...filters })}`),
  getReport: (reportId) => request(`/reports/${id(reportId)}`),
  updateReport: (reportId, update) => request(`/reports/${id(reportId)}`, { method: 'PATCH', body: update }),
  listNotes: (reportId, filters = {}) => request(`/reports/${id(reportId)}/notes${query({ limit: 25, ...filters })}`),
  addNote: (reportId, text) => post(`/reports/${id(reportId)}/notes`, { text }),

  listAudit: (filters = {}) => request(`/audit${query({ limit: 25, ...filters })}`),
};
