class Item : Object {}
void main(string[] args) {
    int n = int.parse(args[1]);
    var list = new Gee.ArrayList<Item>();
    var rem = new Gee.ArrayList<Item>();
    for (int i = 0; i < n; i++) {
        var it = new Item();
        list.add(it);
        // about 27% kept, scattered
        if (((uint64) i * 2654435761UL) % 100 >= 27)
            rem.add(it);
    }
    int64 t0 = GLib.get_monotonic_time();
    list.remove_all(rem);
    int64 t1 = GLib.get_monotonic_time();
    print("gee ArrayList.remove_all: n=%d removed=%d kept=%d  %.1f ms\n", n, rem.size, list.size, (t1 - t0) / 1000.0);
}
