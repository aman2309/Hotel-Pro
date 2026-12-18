'use strict';

// Push notifications for room changes. The room document is the source of
// truth (status EMPTY / BOOKED / CLEANING / CLOSED, plus futureBooking).
// Only real transitions notify; payment edits, sync rewrites and restores
// with an unchanged status stay silent.

function roomLabel(room) {
  const name = typeof room.roomName === 'string' ? room.roomName.trim() : '';
  return name || `Room ${room.roomNumber}`;
}

function formatDate(iso) {
  const d = typeof iso === 'string' ? new Date(iso) : null;
  if (!d || Number.isNaN(d.getTime())) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return `${d.getDate()} ${months[d.getMonth()]}`;
}

function sameText(a, b) {
  return String(a ?? '').trim() === String(b ?? '').trim();
}

function formatDateTime(iso) {
  const day = formatDate(iso);
  if (!day) return '';
  const d = new Date(iso);
  const h = d.getHours();
  const m = String(d.getMinutes()).padStart(2, '0');
  return `${day}, ${h % 12 || 12}:${m} ${h < 12 ? 'AM' : 'PM'}`;
}

function guestPart(name) {
  return typeof name === 'string' && name.trim() ? ` · ${name.trim()}` : '';
}

/// Returns {type, title, body} for a notifiable change, or null.
function describeRoomChange(before, after) {
  if (!before || !after) return null; // created or removed rooms: no push
  if (before.deleted === true || after.deleted === true) return null;
  if (after.roomNumber == null) return null;
  const label = roomLabel(after);
  const from = before.status || 'EMPTY';
  const to = after.status || 'EMPTY';

  // Same stay edited (owner should know): check-in moved, days changed or
  // guest details corrected. A different guest means a new booking instead.
  if (from === 'BOOKED' && to === 'BOOKED') {
    const filled = (a, b) => String(a ?? '').trim() !== '' && sameText(a, b);
    const sameGuest = filled(before.mobile, after.mobile) || filled(before.guestName, after.guestName);
    const checkInMoved = before.bookingTime !== after.bookingTime;
    if (!checkInMoved || sameGuest) {
      const name = (after.guestName || 'Guest').trim();
      const parts = [];
      if (checkInMoved) {
        const when = formatDateTime(after.bookingTime);
        parts.push(`check-in moved${when ? ` to ${when}` : ''}`);
      }
      const oldDays = Number(before.days) || 0;
      const newDays = Number(after.days) || 0;
      if (oldDays !== newDays && newDays > 0) {
        parts.push(`stay ${oldDays} → ${newDays} day${newDays === 1 ? '' : 's'}`);
      }
      const edited = [
        ['guestName', 'name'], ['mobile', 'mobile'], ['idNumber', 'ID number'], ['guestAddress', 'address'],
      ].filter(([key]) => !sameText(before[key], after[key])).map(([, word]) => word);
      if (edited.length) parts.push(`${edited.join(', ')} updated`);
      if (parts.length) {
        const type = checkInMoved ? 'checkin-changed' : edited.length ? 'guest-edited' : 'stay-days';
        return {type, title: `${label} booking updated`, body: `${name} · ${parts.join(' · ')}`};
      }
      if (!checkInMoved) return null;
    }
  }
  if (to === 'BOOKED' && (from !== 'BOOKED' || before.bookingTime !== after.bookingTime)) {
    const days = Number(after.days) > 0 ? ` · ${after.days} day${Number(after.days) === 1 ? '' : 's'}` : '';
    return {type: 'booked', title: `${label} booked`, body: `Guest${guestPart(after.guestName)}${days}`.replace('Guest · ', '')};
  }
  if (from === 'BOOKED' && to !== 'BOOKED') {
    return {type: 'checkout', title: `${label} checked out`,
      body: `${(before.guestName || 'Guest').trim()} checked out${to === 'CLEANING' ? ' · room needs cleaning' : ''}`};
  }
  if (to === 'CLOSED' && from !== 'CLOSED') {
    const reason = typeof after.faultReason === 'string' && after.faultReason.trim() ? after.faultReason.trim() : 'Not available';
    return {type: 'closed', title: `${label} closed`, body: reason};
  }
  if (to === 'CLEANING' && from !== 'CLEANING') {
    return {type: 'cleaning', title: `${label} needs cleaning`, body: 'Marked for cleaning'};
  }
  if (to === 'EMPTY' && (from === 'CLOSED' || from === 'CLEANING')) {
    return {type: 'available', title: `${label} available`, body: 'Ready for booking'};
  }
  if (after.futureBooking === true &&
      (before.futureBooking !== true || before.futureBookingDate !== after.futureBookingDate)) {
    const when = formatDate(after.futureBookingDate);
    return {type: 'advance', title: `${label} advance booking`,
      body: `${(after.futureGuestName || 'Guest').trim()}${when ? ` · ${when}` : ''}`};
  }
  if (before.futureBooking === true && after.futureBooking !== true && to !== 'BOOKED') {
    return {type: 'advance-cancelled', title: `${label} advance booking cancelled`,
      body: (before.futureGuestName || 'Guest').trim()};
  }
  return null;
}

const STALE_TOKEN_CODES = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
  'messaging/invalid-argument',
]);

/// Sends [change] to every registered device of the business and removes
/// tokens FCM reports as dead.
async function notifyBusinessDevices({db, messaging, businessId, roomId, change}) {
  const devices = await db.collection(`businesses/${businessId}/devices`).get();
  const targets = devices.docs
    .map((doc) => ({ref: doc.ref, token: doc.get('token')}))
    .filter((d) => typeof d.token === 'string' && d.token.length > 20);
  if (!targets.length) return {sent: 0, removed: 0};
  const result = await messaging.sendEachForMulticast({
    tokens: targets.map((d) => d.token),
    notification: {title: change.title, body: change.body},
    data: {type: change.type, businessId, roomId},
    android: {
      priority: 'high',
      notification: {channelId: 'room_updates', tag: `room_${roomId}`, sound: 'default'},
    },
    apns: {payload: {aps: {sound: 'default'}}},
  });
  const stale = [];
  result.responses.forEach((response, i) => {
    if (!response.success && STALE_TOKEN_CODES.has(response.error?.code)) stale.push(targets[i].ref);
  });
  await Promise.all(stale.map((ref) => ref.delete()));
  return {sent: result.successCount, removed: stale.length};
}

module.exports = {describeRoomChange, notifyBusinessDevices};
