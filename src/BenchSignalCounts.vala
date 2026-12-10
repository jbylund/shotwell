/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// How many times each kind of notification and statement happened during an operation (BenchmarkTagTiming prints and
// resets them around each operation). Compiled with -Dbenchmark=true only; main thread only.
namespace BenchCounters {

public class SignalCounts {
    private static Gee.HashMap<string, int64?>? counts = null;
    
    public static void hit(string key, int64 n = 1) {
        if (counts == null)
            counts = new Gee.HashMap<string, int64?>();
        int64? current = counts.get(key);
        counts.set(key, (current != null ? current : 0) + n);
    }
    
    public static string take() {
        if (counts == null)
            return "";
        Gee.ArrayList<string> keys = new Gee.ArrayList<string>();
        keys.add_all(counts.keys);
        keys.sort();
        StringBuilder builder = new StringBuilder();
        foreach (string key in keys)
            builder.append("  %s = %s\n".printf(key, counts.get(key).to_string()));
        counts.clear();
        
        return builder.str;
    }
}


public class SignalNameKind {
    // "ViewCollection for Event 123" -> "ViewCollection for Event"
    public static string of(string name) {
        string[] words = name.split(" ");
        if (words.length > 1 && words[words.length - 1].length > 0 && words[words.length - 1].get_char(0).isdigit())
            return string.joinv(" ", words[0:words.length - 1]);
        
        return name;
    }
}

}
