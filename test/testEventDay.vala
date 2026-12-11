// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// Event.is_in_starting_day() as it was before EventDay, with the zone as a parameter
bool was_in_starting_day(DateTime earliest, DateTime time, TimeZone zone) {
    var earliest_tm = earliest.to_timezone(zone);
    var start_boundary = new DateTime(zone, earliest_tm.get_year(), earliest_tm.get_month(),
        earliest_tm.get_day_of_month(), 4, 0, 0);
    if (earliest_tm.get_hour() < 4)
        start_boundary = start_boundary.add_days(-1);
    var end_boundary = start_boundary.add_days(1).add_seconds(-1);

    return time.compare(start_boundary) >= 0 && time.compare(end_boundary) <= 0;
}

const string[] ZONES = { "UTC", "Europe/Berlin", "America/New_York", "Australia/Lord_Howe", "America/Santiago",
    "Asia/Kolkata", "Pacific/Apia" };

// A time is in the day of an event exactly when that day is one of the days that hold the time. The days that can
// hold a time start at most a day and a few hours before it, so the days of earliest photos up to two days around it
// are all the days to try.
void check_time(DateTime time, TimeZone zone) {
    int64[] holding = EventDay.holding(time, zone);
    foreach (int64 hours in new int64[] { -49, -36, -24, -12, -1, 0, 1, 12, 24, 36, 49 }) {
        DateTime earliest = time.add_hours((int) hours);
        bool is_in = was_in_starting_day(earliest, time, zone);
        if (is_in != (EventDay.of_earliest(earliest, zone) in holding)) {
            error("%s: %s at %s in the day of %s: before %s, by the key %s", zone.get_identifier(),
                time.format_iso8601(), zone.get_identifier(), earliest.format_iso8601(), is_in.to_string(),
                (!is_in).to_string());
        }
    }
}

TimeZone zone_of(string name) {
    try {
        return new TimeZone.identifier(name);
    } catch (Error err) {
        error("no time zone %s: %s", name, err.message);
    }
}

// The days of `year` on which the offset of `zone` changes
Gee.List<DateTime> changes_of(TimeZone zone, int year) {
    Gee.List<DateTime> days = new Gee.ArrayList<DateTime>();
    for (DateTime day = new DateTime(zone, year, 1, 1, 12, 0, 0); day.get_year() == year; day = day.add_days(1)) {
        if (day.get_utc_offset() != day.add_days(1).get_utc_offset() || day.get_utc_offset() != day.add_days(-1).get_utc_offset())
            days.add(day);
    }

    return days;
}

void every_minute_of_a_year() {
    foreach (string name in ZONES) {
        TimeZone zone = zone_of(name);
        int year = (name == "Pacific/Apia") ? 2011 : 2024;
        // every minute in UTC and Europe/Berlin, every 7 minutes in the others
        int step = (name == "UTC" || name == "Europe/Berlin") ? 1 : 7;
        DateTime end = new DateTime(zone, year + 1, 1, 1, 0, 0, 0);
        for (DateTime time = new DateTime(zone, year, 1, 1, 0, 0, 0); time.compare(end) < 0;
            time = time.add_minutes(step))
            check_time(time, zone);
    }
}

void every_second_around_the_boundary_and_the_changes() {
    foreach (string name in ZONES) {
        TimeZone zone = zone_of(name);
        int year = (name == "Pacific/Apia") ? 2011 : 2024;
        Gee.List<DateTime> days = changes_of(zone, year);
        foreach (int month in new int[] { 1, 4, 7, 10 })
            days.add(new DateTime(zone, year, month, 15, 12, 0, 0));
        foreach (DateTime day in days) {
            // from 00:00 to 06:00 of the day and of the next day, every second and half a second later
            foreach (int next in new int[] { 0, 1 }) {
                DateTime from = new DateTime(zone, day.get_year(), day.get_month(), day.get_day_of_month(), 0, 0, 0)
                    .add_days(next);
                for (int second = 0; second < 6 * 3600; second++) {
                    check_time(from.add_seconds(second), zone);
                    check_time(from.add_seconds(second + 0.5), zone);
                }
            }
        }
    }
}

void a_fraction_in_the_last_second_is_in_no_day() {
    TimeZone zone = zone_of("UTC");
    DateTime last = new DateTime(zone, 2024, 5, 2, 3, 59, 59.5);
    assert(EventDay.holding(last, zone).length == 0);
    assert(!was_in_starting_day(new DateTime(zone, 2024, 5, 1, 10, 0, 0), last, zone));
    // as the earliest photo, it starts the day before
    assert(EventDay.of_earliest(last, zone) == new DateTime(zone, 2024, 5, 1, 4, 0, 0).to_unix());
    int64[] days = EventDay.holding(new DateTime(zone, 2024, 5, 2, 4, 0, 0.25), zone);
    assert(days.length == 1 && days[0] == new DateTime(zone, 2024, 5, 2, 4, 0, 0).to_unix());
}

// Samoa skipped 2011-12-30: the day of a photo at 03:03 on 12-31 starts a day before 04:00 on 12-31, and holds 04:03
void a_time_after_a_skipped_date_can_be_in_two_days() {
    TimeZone zone = zone_of("Pacific/Apia");
    int64[] days = EventDay.holding(new DateTime(zone, 2011, 12, 31, 4, 3, 0), zone);
    assert(days.length == 2);
    assert(EventDay.of_earliest(new DateTime(zone, 2011, 12, 31, 3, 3, 0), zone) in days);
    assert(EventDay.of_earliest(new DateTime(zone, 2011, 12, 31, 5, 0, 0), zone) in days);
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/event-day/every-minute", every_minute_of_a_year);
    Test.add_func("/event-day/every-second", every_second_around_the_boundary_and_the_changes);
    Test.add_func("/event-day/last-second", a_fraction_in_the_last_second_is_in_no_day);
    Test.add_func("/event-day/skipped-date", a_time_after_a_skipped_date_can_be_in_two_days);
    Test.run();
}
