/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The day of an event: from BOUNDARY_HOUR, local time, on the date of the event's earliest photo (on the date before,
// if that photo is before BOUNDARY_HOUR), to one second before BOUNDARY_HOUR on the next date. A day is named by its
// start, in seconds since the epoch. The end is in whole seconds, so a time with a fraction of a second in the last
// second of a day is in no day. Where a date does not exist in the zone (Samoa skipped 2011-12-30), the days around it
// overlap, and a time can be in two.
namespace EventDay {
    public const int BOUNDARY_HOUR = 4;
    
    // The start of the day of an event whose earliest photo is at `earliest`
    public DateTime start_of(DateTime earliest, TimeZone zone) {
        DateTime local = earliest.to_timezone(zone);
        DateTime start = new DateTime(zone, local.get_year(), local.get_month(), local.get_day_of_month(),
            BOUNDARY_HOUR, 0, 0);
        
        return (local.get_hour() < BOUNDARY_HOUR) ? start.add_days(-1) : start;
    }
    
    public DateTime end_of(DateTime start) {
        return start.add_days(1).add_seconds(-1);
    }
    
    public bool holds(DateTime start, DateTime time) {
        return time.compare(start) >= 0 && time.compare(end_of(start)) <= 0;
    }
    
    // The name of the day of an event whose earliest photo is at `earliest`
    public int64 of_earliest(DateTime earliest, TimeZone zone) {
        return start_of(earliest, zone).to_unix();
    }
    
    // The names of the days that hold `time`, usually one. A start is BOUNDARY_HOUR on a date, or a day before
    // BOUNDARY_HOUR on the next date (start_of()); a day that holds `time` starts on its date or one of the two before.
    public int64[] holding(DateTime time, TimeZone zone) {
        DateTime local = time.to_timezone(zone);
        int64[] days = {};
        for (int back = 2; back >= 0; back--) {
            Date date = Date();
            date.set_dmy((DateDay) local.get_day_of_month(), local.get_month(), (DateYear) local.get_year());
            date.subtract_days(back);
            Date next = date;
            next.add_days(1);
            foreach (DateTime start in new DateTime[] { at_boundary(date, zone),
                at_boundary(next, zone).add_days(-1) }) {
                int64 day = start.to_unix();
                if (holds(start, time) && !(day in days))
                    days += day;
            }
        }
        
        return days;
    }
    
    private DateTime at_boundary(Date date, TimeZone zone) {
        return new DateTime(zone, date.get_year(), (int) date.get_month(), date.get_day(), BOUNDARY_HOUR, 0, 0);
    }
}
