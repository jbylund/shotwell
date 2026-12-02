// The floor of channel 2: the time to put 1,000,000 objects in the structures that a collection and a
// view are made of, with nothing else around them.
//   valac --pkg gee-0.8 --pkg gio-2.0 -X -O2 floor.vala SortedList.vala -o floor && ./floor

class Obj : Object {
    public int64 ordinal;
    public int64 key;
    public Obj(int64 ordinal, int64 key) {
        this.ordinal = ordinal;
        this.key = key;
    }
}

int64 by_ordinal(void *a, void *b) {
    return ((Obj *) a)->ordinal - ((Obj *) b)->ordinal;
}

int64 by_key(void *a, void *b) {
    int64 r = ((Obj *) a)->key - ((Obj *) b)->key;
    return (r != 0) ? r : ((Obj *) a)->ordinal - ((Obj *) b)->ordinal;
}

int64 key_of(void *a) {
    return ((Obj *) a)->key;
}

int64 timed(string what, int64 start) {
    int64 now = get_monotonic_time();
    print("%-58s %6lld ms\n", what, (now - start) / 1000);
    return now;
}

void main() {
    int n = 1000000;
    Rand rand = new Rand.with_seed(7);
    int64 t = get_monotonic_time();
    Gee.ArrayList<Obj> objs = new Gee.ArrayList<Obj>();
    for (int i = 0; i < n; i++)
        objs.add(new Obj(i, rand.int_range(0, 1 << 30)));
    t = timed("make 1,000,000 objects (g_object_new + 2 fields) into an ArrayList", t);

    Gee.HashSet<Obj> set = new Gee.HashSet<Obj>();
    set.add_all(objs);
    t = timed("Gee.HashSet.add_all, no presize", t);

    Gee.HashMap<Obj, Obj> map = new Gee.HashMap<Obj, Obj>();
    foreach (Obj o in objs)
        map.set(o, o);
    t = timed("Gee.HashMap.set for each (the source map of a view)", t);

    Gee.ArrayList<Obj> copy = new Gee.ArrayList<Obj>();
    foreach (Obj o in objs)
        copy.add(o);
    t = timed("ArrayList.add for each, iterating a Gee.ArrayList", t);

    SortedList<Obj> list = new SortedList<Obj>();
    list.resort(by_ordinal);
    list.add_all(objs);
    t = timed("SortedList.add_all in the order of the comparator (ordinal)", t);

    SortedList<Obj> list2 = new SortedList<Obj>();
    list2.resort(by_key);
    list2.add_all(objs);
    t = timed("SortedList.add_all, comparator on a random key", t);

    SortedList<Obj> list3 = new SortedList<Obj>();
    list3.resort_by_key(by_key, key_of, false);
    list3.add_all(objs);
    t = timed("SortedList.add_all, then resort_by_key (integer key)", t);

    int found = 0;
    foreach (Obj o in objs)
        if (set.contains(o))
            found++;
    t = timed("1,000,000 HashSet.contains", t);
    assert(found == n);
}
