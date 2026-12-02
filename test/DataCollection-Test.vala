// SPDX-FileCopyrightText: Software Freedom Conservancy Inc.
// SPDX-License-Identifier: LGPL-2.1-or-later

// The parts of src/core/util.vala and src/util/misc.vala that DataCollection uses (the rest of
// those files needs Gtk).
public interface Marker : Object {
    public abstract void mark(DataObject object);
    public abstract void unmark(DataObject object);
    public abstract bool toggle(DataObject object);
    public abstract void mark_many(Gee.Collection<DataObject> list);
    public abstract void unmark_many(Gee.Collection<DataObject> list);
    public abstract void mark_all();
    public abstract int get_count();
    public abstract Gee.Collection<DataObject> get_all();
}

public class SingletonCollection<G> : Gee.ArrayList<G> {
    public SingletonCollection(G object) {
        add(object);
    }
}

public delegate bool MarkedAction(DataObject object, Object? user);

public delegate bool ValueEqualFunc(Value a, Value b);

public bool bool_value_equals(Value a, Value b) {
    return (bool) a == (bool) b;
}

public bool int_value_equals(Value a, Value b) {
    return (int) a == (int) b;
}

public delegate bool ProgressMonitor(uint64 current, uint64 total, bool do_event_loop = true);

class Item : DataObject {
    private string name;

    public Item(string name) {
        base ();
        this.name = name;
    }

    public override string get_name() {
        return name;
    }

    public override string to_string() {
        return name;
    }
}

// Gives the test access to the protected copy of the DataSet.
class TestCollection : DataCollection {
    public TestCollection(string name) {
        base (name);
    }

    public int copy_count() {
        return get_dataset_copy().get_count();
    }

    public bool copy_contains(DataObject object) {
        return get_dataset_copy().contains(object);
    }
}

Gee.ArrayList<Item> make_items(int count) {
    Gee.ArrayList<Item> items = new Gee.ArrayList<Item>();
    for (int ctr = 0; ctr < count; ctr++)
        items.add(new Item("item %d".printf(ctr)));

    return items;
}

void add_membership_tests() {
    Test.add_func("/data_collection/add_many_and_contains", () => {
        TestCollection collection = new TestCollection("test");
        Gee.ArrayList<Item> items = make_items(1000);
        Item outsider = new Item("outsider");

        Gee.Collection<DataObject> added = collection.add_many(items);
        assert(added.size == 1000);
        assert(collection.get_count() == 1000);
        foreach (Item item in items) {
            assert(collection.contains(item));
            assert(item.is_member_of(collection));
        }
        assert(!collection.contains(outsider));
        assert(!outsider.is_member_of(collection));

        // objects that are in the collection are not added again
        assert(collection.add_many(items).size == 0);
        assert(!collection.add(items[5]));
        assert(collection.get_count() == 1000);
    });

    Test.add_func("/data_collection/remove", () => {
        TestCollection collection = new TestCollection("test");
        Gee.ArrayList<Item> items = make_items(100);
        collection.add_many(items);

        Marker marker = collection.start_marking();
        for (int ctr = 0; ctr < 100; ctr += 2)
            marker.mark(items[ctr]);
        collection.remove_marked(marker);

        assert(collection.get_count() == 50);
        for (int ctr = 0; ctr < 100; ctr++) {
            assert(collection.contains(items[ctr]) == (ctr % 2 == 1));
            assert(items[ctr].has_membership() == (ctr % 2 == 1));
        }

        // an object that has been removed may be added again, to another collection as well
        TestCollection other = new TestCollection("other");
        assert(other.add(items[0]));
        assert(other.contains(items[0]));
        assert(!collection.contains(items[0]));

        collection.clear();
        assert(collection.get_count() == 0);
        foreach (Item item in items)
            assert(!collection.contains(item));
    });

    Test.add_func("/data_collection/dataset_copy", () => {
        TestCollection collection = new TestCollection("test");
        Gee.ArrayList<Item> items = make_items(300);
        collection.add_many(items);

        assert(collection.copy_count() == 300);
        foreach (Item item in items)
            assert(collection.copy_contains(item));
        assert(!collection.copy_contains(new Item("outsider")));
    });
}

void main(string[] args) {
    Test.init(ref args);
    add_membership_tests();
    Test.run();
}
