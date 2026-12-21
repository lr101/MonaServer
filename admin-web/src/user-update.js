export const securityStates = {
  normal: 'Normal',
  password_disabled: 'Password disabled',
  compromised: 'Compromised',
  secured_manual_recovery_required: 'Locked, needs recovery',
};

// An account can be "normal" and still have its password restricted.
export const isRestricted = (user) => user.securityState === 'normal' && (user.passwordDisabled || user.passwordResetRequired);

export const formValues = (user) => ({
  username: user.username,
  email: user.email ?? '',
  securityState: isRestricted(user) ? 'restricted' : user.securityState,
  emailsAllowed: !user.communicationOptOut,
  pushAllowed: !user.pushOptedOut,
  isAdmin: user.isAdmin,
});

/** Builds a PATCH body with only the changed fields, or null without changes. */
export function userUpdate(user, values) {
  const before = formValues(user);
  const update = {};
  if (values.username.trim() !== before.username) update.username = values.username.trim();
  if (values.email.trim() && values.email.trim() !== before.email) update.email = values.email.trim();
  if (values.securityState !== before.securityState) {
    if (before.securityState === 'restricted' && values.securityState === 'normal') {
      update.passwordDisabled = false;
      update.passwordResetRequired = false;
    } else {
      update.securityState = values.securityState;
    }
  }
  if (values.emailsAllowed !== before.emailsAllowed) update.communicationOptOut = !values.emailsAllowed;
  if (values.pushAllowed !== before.pushAllowed) update.pushOptedOut = !values.pushAllowed;
  if (values.isAdmin !== before.isAdmin) update.isAdmin = values.isAdmin;
  return Object.keys(update).length ? { expectedAuthGeneration: user.authGeneration, ...update } : null;
}

export const signsOut = (update) =>
  ['email', 'securityState', 'passwordDisabled', 'passwordResetRequired'].some((field) => field in update);

export const canReceiveLoginLink = (user) =>
  Boolean(user.email) && user.accountActivated && user.securityState === 'normal' && !isRestricted(user);
