const {test} = require('node:test');
const assert = require('node:assert/strict');
const {describeRoomChange, notifyBusinessDevices} = require('./room_notifications');

const room = (extra) => ({roomNumber: 103, status: 'EMPTY', schemaVersion: 3, ...extra});

test('new booking notifies with guest and days', () => {
  const c = describeRoomChange(room(), room({status: 'BOOKED', guestName: 'Aman', days: 2, bookingTime: 't1'}));
  assert.deepEqual(c, {type: 'booked', title: 'Room 103 booked', body: 'Aman · 2 days'});
});

test('custom room name is used', () => {
  const c = describeRoomChange(room({roomName: 'Suite A'}), room({roomName: 'Suite A', status: 'CLOSED', faultReason: 'AC repair'}));
  assert.equal(c.title, 'Suite A closed');
  assert.equal(c.body, 'AC repair');
});

test('checkout, cleaning and reopening notify', () => {
  assert.equal(describeRoomChange(room({status: 'BOOKED', guestName: 'Aman'}), room({status: 'CLEANING'})).type, 'checkout');
  assert.equal(describeRoomChange(room({status: 'CLEANING'}), room()).type, 'available');
  assert.equal(describeRoomChange(room(), room({status: 'CLEANING'})).type, 'cleaning');
});

test('edits that keep the same booking stay silent', () => {
  const booked = room({status: 'BOOKED', guestName: 'Aman', bookingTime: 't1', advance: 0});
  assert.equal(describeRoomChange(booked, {...booked, advance: 500, partPayments: [{amount: 500}]}), null);
  assert.equal(describeRoomChange(room(), room({normalRent: 1500})), null);
});

test('a new booking on an already booked room id notifies again', () => {
  const c = describeRoomChange(room({status: 'BOOKED', bookingTime: 't1'}), room({status: 'BOOKED', bookingTime: 't2', guestName: 'Ravi'}));
  assert.equal(c.type, 'booked');
});

test('advance booking added and cancelled', () => {
  const a = describeRoomChange(room(), room({futureBooking: true, futureGuestName: 'Neha', futureBookingDate: '2026-12-05T12:00:00.000'}));
  assert.deepEqual(a, {type: 'advance', title: 'Room 103 advance booking', body: 'Neha · 5 Dec'});
  assert.equal(describeRoomChange(room({futureBooking: true, futureGuestName: 'Neha'}), room()).type, 'advance-cancelled');
});

test('edits to a booked stay notify the owner', () => {
  const booked = room({status: 'BOOKED', guestName: 'Aman', mobile: '9876543210', bookingTime: 't1', days: 3});
  const days = describeRoomChange(booked, {...booked, days: 2});
  assert.equal(days.type, 'stay-days');
  assert.equal(days.body, 'Aman · stay 3 → 2 days');
  const guest = describeRoomChange(booked, {...booked, guestName: 'Aman Kumar', idNumber: '1234'});
  assert.equal(guest.type, 'guest-edited');
  assert.equal(guest.body, 'Aman Kumar · name, ID number updated');
  const moved = describeRoomChange(booked, {...booked, bookingTime: '2026-12-08T09:30:00.000'});
  assert.equal(moved.type, 'checkin-changed');
});

test('created, deleted and tombstoned rooms are silent', () => {
  assert.equal(describeRoomChange(null, room({status: 'BOOKED'})), null);
  assert.equal(describeRoomChange(room(), null), null);
  assert.equal(describeRoomChange(room(), {deleted: true}), null);
});

test('sends to every device and removes dead tokens', async () => {
  const deleted = [];
  const docs = ['tokA'.padEnd(30, 'x'), 'tokB'.padEnd(30, 'x')].map((token, i) => ({
    ref: {delete: async () => deleted.push(i)}, get: () => token,
  }));
  const db = {collection: () => ({get: async () => ({docs})})};
  let sentMessage;
  const messaging = {sendEachForMulticast: async (m) => {
    sentMessage = m;
    return {successCount: 1, responses: [{success: true}, {success: false, error: {code: 'messaging/registration-token-not-registered'}}]};
  }};
  const out = await notifyBusinessDevices({db, messaging, businessId: 'b1', roomId: 'room_103',
    change: {type: 'booked', title: 'Room 103 booked', body: 'Aman'}});
  assert.deepEqual(out, {sent: 1, removed: 1});
  assert.deepEqual(deleted, [1]);
  assert.equal(sentMessage.android.notification.channelId, 'room_updates');
  assert.equal(sentMessage.tokens.length, 2);
});
