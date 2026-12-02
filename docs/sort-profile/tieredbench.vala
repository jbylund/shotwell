// Gee.ArrayList against TieredList (src/TieredList.vala of a branch, or a candidate) on the work a
// SortedList gives its list.  Needs nothing of Shotwell.  Built and run by run-tieredbench.sh,
// with tieredbench-suite.vala.in made into one copy per list type, so that every loop calls the
// list through its class and not through the Gee.List interface.
//
//   tieredbench LABEL SUBJECT N [GROUPS]
//
// SUBJECT is "array" or "tiered", or "tiered:MODE" for a way of adding a sorted batch that the
// list of this build has (see tiered.add_batch).  GROUPS is a comma list of grow, batch, get,
// foreach, iter, ends, indexof (all of them when it is left out).  Prints one TSV line per
// measurement: LABEL SUBJECT N OP VALUE UNIT.

public class Item : Object {
    public int64 key;
    public int64 id;

    public Item(int64 key, int64 id) {
        this.key = key;
        this.id = id;
    }

    // read through a call, as Thumbnail.exposure_time_ascending_comparator reads the exposure time
    public int64 get_key() {
        return key;
    }
}

public delegate int64 Comparator(void *a, void *b);

int64 item_cmp(void *a, void *b) {
    int64 r = ((Item *) a)->get_key() - ((Item *) b)->get_key();

    return (r != 0) ? r : ((Item *) a)->id - ((Item *) b)->id;
}

// held as SortedList holds its comparator, so that every call goes through the pointer
unowned Comparator? the_cmp = null;

// the size of the batch of an import flush, and how many there are in an import of 3,000 photos
const int BATCH = 200;
const int FLUSHES = 14;

int64 next_id = 0;

double now_us() {
    return (double) GLib.get_monotonic_time();
}

int64 rand64(Rand rnd, int64 bound) {
    return (int64) rnd.double_range(0, (double) bound);
}

// a batch of BATCH new items with keys in 0 .. bound, sorted
Item[] make_batch(Rand rnd, int64 bound) {
    int64[] keys = new int64[BATCH];
    for (int ctr = 0; ctr < BATCH; ctr++)
        keys[ctr] = rand64(rnd, bound);
    for (int i = 1; i < BATCH; i++) {
        int64 key = keys[i];
        int j = i - 1;
        while (j >= 0 && keys[j] > key) {
            keys[j + 1] = keys[j];
            j--;
        }
        keys[j + 1] = key;
    }

    Item[] batch = new Item[BATCH];
    for (int ctr = 0; ctr < BATCH; ctr++)
        batch[ctr] = new Item(keys[ctr], next_id++);

    return batch;
}

// keys for a sorted list of n items, and the largest
int64[] sorted_keys(Rand rnd, int n, out int64 last) {
    int64[] keys = new int64[n];
    int64 key = 0;
    for (int ctr = 0; ctr < n; ctr++) {
        key += 1 + rnd.int_range(0, 1 << 20);
        keys[ctr] = key;
    }
    last = key;

    return keys;
}

void emit(string label, string subject, int n, string op, double value, string unit) {
    print("%s\t%s\t%d\t%s\t%.4f\t%s\n", label, subject, n, op, value, unit);
}

namespace array {
    // Inserting an item moves every item after it with one memory move, which costs about this
    // many times less per item than taking a reference when the list is rewritten
    // (REWRITE_COST_PER_MOVE of SortedList, joe/import-v2)
    const int64 REWRITE_COST_PER_MOVE = 128;

    // SortedList.add_sorted_batch of joe/import-v2, after the batch is sorted
    void add_batch(Gee.ArrayList<Item> list, Item[] batch, string mode) {
        int add_count = batch.length;
        int list_count = list.size;
        if (list_count == 0 || compare_to_item(list, list_count - 1, batch[0]) <= 0) {
            for (int ctr = 0; ctr < add_count; ctr++)
                list.add(batch[ctr]);

            return;
        }

        int[] positions = find_positions(list, batch);

        int64 insert_moves = 0;
        for (int ctr = 0; ctr < add_count; ctr++)
            insert_moves += (list_count - positions[ctr]) + (add_count - 1 - ctr);

        int first = positions[0];
        int merged_count = (list_count - first) + add_count;

        if (insert_moves <= (int64) merged_count * REWRITE_COST_PER_MOVE) {
            for (int ctr = add_count - 1; ctr >= 0; ctr--)
                list.insert(positions[ctr], batch[ctr]);
        } else {
            Item[] merged = new Item[merged_count];
            int out_index = 0;
            int from = first;
            for (int ctr = 0; ctr < add_count; ctr++) {
                while (from < positions[ctr])
                    merged[out_index++] = list.get(from++);
                merged[out_index++] = batch[ctr];
            }
            while (from < list_count)
                merged[out_index++] = list.get(from++);

            for (int ctr = 0; ctr < merged_count; ctr++) {
                if (first + ctr < list_count)
                    list.set(first + ctr, merged[ctr]);
                else
                    list.add(merged[ctr]);
            }
        }
    }

    // The cheaper of removing each from the back and closing the gaps in one pass, by the same
    // count of moves
    void remove_indexes(Gee.ArrayList<Item> list, int[] indexes) {
        int total = indexes.length;
        int count = list.size;
        int64 remove_moves = 0;
        for (int ctr = 0; ctr < total; ctr++)
            remove_moves += count - indexes[ctr];
        int first = indexes[0];
        if (remove_moves <= (int64) (count - first) * REWRITE_COST_PER_MOVE) {
            for (int ctr = total - 1; ctr >= 0; ctr--)
                list.remove_at(indexes[ctr]);

            return;
        }

        int into = first;
        int next = 0;
        for (int from = first; from < count; from++) {
            if (next < total && indexes[next] == from) {
                next++;
                continue;
            }
            if (into != from)
                list.set(into, list.get(from));
            into++;
        }
        while (list.size > into)
            list.remove_at(list.size - 1);
    }
}

namespace tiered {
    // base: SortedList of joe/import-v2-tiered, the search through get() and insert_many()
    void add_batch(TieredList<Item> list, Item[] batch, string mode) {
        int add_count = batch.length;
        int list_count = list.size;
        if (list_count == 0 || compare_to_item(list, list_count - 1, batch[0]) <= 0) {
            for (int ctr = 0; ctr < add_count; ctr++)
                list.add(batch[ctr]);

            return;
        }

        if (mode == "base") {
            int[] positions = find_positions(list, batch);
            Gee.ArrayList<Item> sorted_items = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < add_count; ctr++)
                sorted_items.add(batch[ctr]);
            list.insert_many(positions, sorted_items);

            return;
        }
#if HAVE_UPPER_BOUND
        if (mode == "ub") {
            int[] positions = new int[add_count];
            int low = 0;
            for (int ctr = 0; ctr < add_count; ctr++) {
                low = list.upper_bound(batch[ctr], the_cmp, low);
                positions[ctr] = low;
            }
            Gee.ArrayList<Item> sorted_items = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < add_count; ctr++)
                sorted_items.add(batch[ctr]);
            list.insert_many(positions, sorted_items);

            return;
        }
#endif
#if HAVE_CURSOR
        if (mode == "cursor") {
            int[] positions = list.upper_bounds(batch, the_cmp);
            Gee.ArrayList<Item> sorted_items = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < add_count; ctr++)
                sorted_items.add(batch[ctr]);
            list.insert_many(positions, sorted_items);

            return;
        }
#endif
#if HAVE_INSERT_SORTED
        if (mode == "fused") {
            list.insert_sorted(batch, the_cmp);

            return;
        }
#endif
        error("this build has no mode %s", mode);
    }

    void remove_indexes(TieredList<Item> list, int[] indexes) {
        list.remove_indexes(indexes);
    }
}

void main(string[] args) {
    if (args.length < 4) {
        printerr("usage: tieredbench LABEL SUBJECT N [GROUPS]\n");
        Process.exit(2);
    }
    the_cmp = item_cmp;
    string label = args[1];
    string subject = args[2];
    int n = int.parse(args[3]);
    string groups = (args.length > 4) ? args[4] : "grow,batch,get,foreach,iter,ends,indexof";

    if (subject == "array") {
        array.run(label, subject, n, groups);
    } else if (subject.has_prefix("tiered")) {
        string mode = subject.has_prefix("tiered:") ? subject.substring(7) : "base";
        tiered.run(label, subject, n, groups, mode);
    } else {
        printerr("unknown subject %s\n", subject);
        Process.exit(2);
    }
}
