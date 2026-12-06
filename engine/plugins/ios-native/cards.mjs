// What the app draws under a native command in the chat: the event that was added, the places that
// were found, the route. Built from the capability's own result, which the model never reads in this
// form (it reads the tool's rendered text), and written beside the call as a plugin record, which
// stays out of the model's history too. So nothing here touches what the model is sent.
//
// A card only for something that happened and has something to show: a write the user went
// through with, a list that is not empty. A cancelled sheet, an unchanged update and an empty
// search get none; the row above the card already says what happened.

/** How many items a list card shows; the rest is a count. */
export const SHOWN = 3;

const pick = (object, keys) => {
  const out = {};
  for (const key of keys) {
    if (object?.[key] !== undefined && object[key] !== null && object[key] !== '') out[key] = object[key];
  }
  return out;
};

const EVENT = ['title', 'start', 'end', 'allDay', 'calendar', 'color', 'location'];
const REMINDER = ['title', 'due', 'list', 'color', 'completed', 'priority'];
const ALARM = ['title', 'hour', 'minute', 'repeatWeekdays'];
const PLACE = ['name', 'address', 'latitude', 'longitude', 'phone', 'mapsUrl'];

const point = (latitude, longitude) =>
  typeof latitude === 'number' && typeof longitude === 'number' ? { latitude, longitude } : undefined;

function list(kind, items, keys, total, extra = {}) {
  if (!Array.isArray(items) || items.length === 0) return undefined;
  return {
    kind,
    [kind]: items.slice(0, SHOWN).map(item => pick(item, keys)),
    total: typeof total === 'number' && total >= items.length ? total : items.length,
    ...extra,
  };
}

const minuteOfDay = alarm => (Number(alarm?.hour) || 0) * 60 + (Number(alarm?.minute) || 0);
const byTimeOfDay = alarms => (Array.isArray(alarms) ? [...alarms].sort((a, b) => minuteOfDay(a) - minuteOfDay(b)) : alarms);

const builders = {
  calendar(args, value) {
    if (args.action === 'list') return list('events', value.events, EVENT, value.total);
    if (value.event === undefined) return undefined;
    if (args.action === 'create' && value.saved) return { kind: 'event', action: 'created', event: pick(value.event, EVENT) };
    if (args.action === 'update' && value.saved) {
      return { kind: 'event', action: 'updated', event: pick(value.event, EVENT), before: pick(value.before, EVENT) };
    }
    if (args.action === 'delete' && value.deleted) return { kind: 'event', action: 'deleted', event: pick(value.event, EVENT) };
    return undefined;
  },

  reminders(args, value) {
    if (args.action === 'list') return list('reminders', value.reminders, REMINDER, value.total);
    if (value.reminder === undefined) return undefined;
    const action = args.action === 'create' && value.saved ? 'created'
      : args.action === 'complete' && value.saved ? 'completed'
        : args.action === 'delete' && value.deleted ? 'deleted' : undefined;
    return action && { kind: 'reminder', action, reminder: pick(value.reminder, REMINDER) };
  },

  alarm(args, value) {
    // AlarmKit lists them in no order; by time of day, as Clock does, so the three shown are the
    // morning's first and not three at random.
    if (args.action === 'list') return list('alarms', byTimeOfDay(value.alarms), ALARM, value.total);
    if (args.action === 'create' && value.created) {
      return { kind: 'alarm', action: 'created', alarm: pick(args, ALARM) };
    }
    if (args.action === 'cancel' && value.cancelled && value.alarm) {
      return { kind: 'alarm', action: 'cancelled', alarm: pick(value.alarm, ALARM) };
    }
    return undefined;
  },

  maps(args, value) {
    if (args.action === 'search') {
      const places = (value.places ?? []).filter(place => point(place.latitude, place.longitude));
      // The rest of what the model was shown, not drawn: a later route to one of them is named after it.
      const others = places.slice(SHOWN).map(place => pick(place, ['name', 'latitude', 'longitude']));
      return list('places', places, PLACE, value.total, {
        ...(args.query ? { query: args.query } : {}),
        ...(others.length ? { others } : {}),
      });
    }
    if (typeof value.seconds !== 'number') return undefined;
    const from = point(args.fromLatitude, args.fromLongitude);
    const to = point(args.toLatitude, args.toLongitude);
    if (!from || !to) return undefined;
    // Just the points: the names native gives back are the coordinates again, written for the model.
    // The app names the ends after places earlier cards in the conversation showed.
    return { kind: 'route', ...pick(value, ['seconds', 'meters', 'mode', 'name']), from, to };
  },

  location(args, value) {
    if (args.action !== 'current' || !point(value.latitude, value.longitude)) return undefined;
    return { kind: 'here', ...pick(value, ['latitude', 'longitude', 'accuracyMeters']) };
  },
};

/** Tools that can have a card, by tool name. */
export const CARD_TOOLS = new Set(Object.keys(builders));

/**
 * The card for one finished call, or undefined when it has none.
 * @param name - the tool's name (`calendar`, `maps`…).
 * @param args - the arguments the call ran with.
 * @param value - its result value.
 */
export function cardFor(name, args, value) {
  const build = builders[name];
  if (!build || !args || typeof args !== 'object' || !value || typeof value !== 'object') return undefined;
  try {
    return build(args, value);
  } catch {
    return undefined;
  }
}
