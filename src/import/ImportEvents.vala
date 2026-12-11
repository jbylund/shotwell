/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The events that an import made, by the days that they cover (EventDay), so that a photo finds its event in one
// step: of the events whose day holds the photo's time, the first one made, as a walk over all of them in that order
// finds it. An event is under the day of its earliest photo, counting the photos of the flush that are to join it,
// or under none if it has no photo. A user can change the events while the import runs (move their photos, empty
// them, change a photo's time); an event then sends an alteration with "metadata:time", or leaves the collection
// when its last photo goes.
public class ImportEvents : Object {
    private Gee.List<Event> made = new Gee.ArrayList<Event>();
    private Gee.Map<Event, int> order = new Gee.HashMap<Event, int>();
    // the time of each placed event's earliest photo, and each day's events in the order they were made
    private Gee.Map<Event, DateTime> earliest = new Gee.HashMap<Event, DateTime>();
    private Gee.Map<int64?, Gee.SortedSet<Event>> by_day = new Gee.HashMap<int64?, Gee.SortedSet<Event>>(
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
            Gee.SortedSet<Event>? events = by_day.get(day);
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

    // A photo at `time` is to join `event`
    public void join(Event event, DateTime time) {
        DateTime? now = earliest.get(event);
        if (now == null || time.compare(now) < 0)
            place(event, time);
    }

    // Puts `event` under the day of its earliest photo now
    private void update(Event event) {
        DateTime? time = event.get_start_time();
        if (time != null)
            place(event, time);
        else
            unplace(event);
    }

    private void place(Event event, DateTime time) {
        unplace(event);
        earliest.set(event, time);
        int64 day = EventDay.of_earliest(time, Application.timezone);
        Gee.SortedSet<Event>? events = by_day.get(day);
        if (events == null) {
            events = in_order_made(order);
            by_day.set(day, events);
        }
        events.add(event);
    }
    
    // static, so that the set does not hold this
    private static Gee.SortedSet<Event> in_order_made(Gee.Map<Event, int> order) {
        return new Gee.TreeSet<Event>((a, b) => { return order.get(a) - order.get(b); });
    }

    private void unplace(Event event) {
        DateTime? time;
        if (!earliest.unset(event, out time))
            return;

        int64 day = EventDay.of_earliest(time, Application.timezone);
        Gee.SortedSet<Event> events = by_day.get(day);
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
    // import did before ImportEvents, with the earliest photo of each that join() and the events' alterations
    // keep; check_all(), before and after each flush, checks those against the events' photos. The run stops if
    // either finds a difference.
    private void check(DateTime time, Event? found) {
        if (Environment.get_variable("SHOTWELL_BENCHMARK_CHECK_EVENTS") != "1")
            return;

        Event? walked = null;
        foreach (Event event in made) {
            DateTime? start = earliest.get(event);
            if (start != null && EventDay.holds(EventDay.start_of(start, Application.timezone), time)) {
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

    public void check_all() {
        if (Environment.get_variable("SHOTWELL_BENCHMARK_CHECK_EVENTS") != "1")
            return;

        foreach (Event event in made) {
            DateTime? kept = earliest.get(event), now = event.get_start_time();
            if ((kept == null) != (now == null) || (kept != null && kept.compare(now) != 0)) {
                error("The events of the import: %s starts at %s, and ImportEvents has %s", event.to_string(),
                    (now != null) ? now.format_iso8601() : "none", (kept != null) ? kept.format_iso8601() : "none");
            }
        }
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
