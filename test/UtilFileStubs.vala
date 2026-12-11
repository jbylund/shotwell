/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// util/file.vala needs these from core/util.vala and util/string.vala
public delegate bool ProgressMonitor(uint64 current, uint64 total, bool do_event_loop = true);

public DateTime? coarsify_date_time(DateTime? dt) {
    return (dt == null) ? null : dt.add(-dt.get_microsecond());
}

public long find_last_offset(string str, char c) {
    long offset = str.length;
    while (--offset >= 0) {
        if (str[offset] == c)
            return offset;
    }

    return -1;
}
