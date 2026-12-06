/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The events that an import made, by the days that they cover (EventDay), so that a photo finds its event in one
// step: of the events whose day holds the photo's time, the first one made, as a walk over all of them in that order
// finds it. An event is under the day of its earliest photo now, or under none if it has no photo. The import puts
// an event there again after each photo joins it; a user can change the events while the import runs (move their
// photos, empty them, change a photo's time), and an event then says so (an alteration with "metadata:time"), or
// leaves the collection when its last photo goes.
public class ImportEvents : Object {
    private Gee.List<Event> made = new Gee.ArrayList<Event>();
    private Gee.Map<Event, int> order = new Gee.HashMap<Event, int>();
    // the time of each placed event's earliest photo, and each day's events in the order they were made
    private Gee.Map<Event, DateTime> earliest = new Gee.HashMap<Event, DateTime>();
    private Gee.Map<int64?, Gee.List<Event>> by_day = new Gee.HashMap<int64?, Gee.List<Event>>(
        (day) => { return int64_hash(day); }, (a, b) => { return int64_equal(a, b); });

    ~ImportEvents() {
        if (made.size > 0) {
            Event.global.items_altered.disconnect(on_events_altered);
            Event.global.items_removed.disconnect(on_events_removed);
        }
    }

    // The event made by this import whose day holds `time`, or null
    public Event? find(DateTime time) {
        Event? found = null;
        foreach (int64 day in EventDay.holding(time, Application.timezone)) {
            Gee.List<Event>? events = by_day.get(day);
            if (events != null && (found == null || order.get(events.first()) < order.get(found)))
                found = events.first();
        }
#if BENCHMARK
        check(time, found);
#endif

        return found;
    }

    // An event made by this import, before a photo joins it
    public void add(Event event) {
        if (made.size == 0) {
            Event.global.items_altered.connect(on_events_altered);
            Event.global.items_removed.connect(on_events_removed);
        }
        order.set(event, made.size);
        made.add(event);
    }

    // Puts `event` under the day of its earliest photo now
    public void update(Event event) {
        unplace(event);
        DateTime? time = event.get_start_time();
        if (time == null)
            return;

        earliest.set(event, time);
        int64 day = EventDay.of_earliest(time, Application.timezone);
        Gee.List<Event>? events = by_day.get(day);
        if (events == null) {
            events = new Gee.ArrayList<Event>();
            by_day.set(day, events);
        }
        int at = 0;
        while (at < events.size && order.get(events.get(at)) < order.get(event))
            at++;
        events.insert(at, event);
    }

    private void unplace(Event event) {
        DateTime? time;
        if (!earliest.unset(event, out time))
            return;

        int64 day = EventDay.of_earliest(time, Application.timezone);
        Gee.List<Event> events = by_day.get(day);
        events.remove(event);
        if (events.size == 0)
            by_day.unset(day);
    }

    private void on_events_altered(Gee.Map<DataObject, Alteration> items) {
        foreach (Gee.Map.Entry<DataObject, Alteration> item in items.entries) {
            Event? event = item.key as Event;
            if (event != null && order.has_key(event) && item.value.has_detail("metadata", "time"))
                update(event);
        }
    }

    // an event without photos is under no day, and may be destroyed: it is not read
    private void on_events_removed(Gee.Iterable<DataObject> removed) {
        foreach (DataObject object in removed) {
            Event? event = object as Event;
            if (event != null)
                unplace(event);
        }
    }

#if BENCHMARK
    // SHOTWELL_BENCHMARK_CHECK_EVENTS=1: each lookup also walks the events in the order they were made, as the
    // import did before ImportEvents, and the run stops if the two find different events
    private void check(DateTime time, Event? found) {
        if (Environment.get_variable("SHOTWELL_BENCHMARK_CHECK_EVENTS") != "1")
            return;

        Event? walked = null;
        foreach (Event event in made) {
            if (event.is_in_starting_day(time)) {
                walked = event;
                break;
            }
        }
        if (walked != found) {
            error("The events of the import: a photo at %s finds %s, and the walk %s", time.format_iso8601(),
                (found != null) ? found.to_string() : "none", (walked != null) ? walked.to_string() : "none");
        }
        EventCounts.checked++;
    }

    // SHOTWELL_BENCHMARK_EDIT_EVENTS_AFTER_FLUSH: what a user can do to the import's events while it runs, as the
    // commands do it: the earliest photo of the first event moves to the second, the photos of the third move to the
    // fourth, which empties it, and the earliest photo of the fifth moves 3 days and 7 hours later
    public void edit_as_a_user() {
        if (made.size < 5)
            return;

        MediaSource? first = earliest_of(made[0]);
        if (first != null)
            first.set_event(made[1]);
        // get_media() is a view of the event's photos, which the moves change
        foreach (MediaSource media in new Gee.ArrayList<MediaSource>.wrap(made[2].get_media().to_array()))
            media.set_event(made[3]);
        MediaSource? fifth = earliest_of(made[4]);
        if (fifth != null) {
            Dateable dateable = (Dateable) fifth;
            dateable.set_exposure_time(fifth.get_exposure_time().add_days(3).add_hours(7));
        }
        EventCounts.edits++;
        warning("BENCH edited the events of the import: %d events, %d photos left in the third",
            made.size, made[2].get_media_count());
    }

    private static MediaSource? earliest_of(Event event) {
        MediaSource? earliest = null;
        foreach (MediaSource media in event.get_media()) {
            if (media.get_exposure_time() != null && (earliest == null
                || media.get_exposure_time().compare(earliest.get_exposure_time()) < 0))
                earliest = media;
        }

        return earliest;
    }
#endif
}
