// SPDX-FileCopyrightText: Software Freedom Conservancy Inc.
// SPDX-License-Identifier: LGPL-2.1-or-later

// Items are ordered by key, then by tie, so every item has a place and the sorted order is unique.
class Item : Object {
    public int64 key;
    public int tie;

    public Item(int64 key, int tie) {
        this.key = key;
        this.tie = tie;
    }
}

int64 item_comparator(void *a, void *b) {
    Item *x = (Item *) a;
    Item *y = (Item *) b;

    if (x->key != y->key)
        return (x->key < y->key) ? -1 : 1;

    return x->tie - y->tie;
}

// A comparator that sorts the other way, ties included
int64 item_comparator_descending(void *a, void *b) {
    return -item_comparator(a, b);
}

int64 item_key(void *item) {
    return ((Item *) item)->key;
}

Gee.ArrayList<Item> make_items(int count, int distinct_keys) {
    Rand rand = new Rand.with_seed(count + distinct_keys);
    Gee.ArrayList<Item> items = new Gee.ArrayList<Item>();
    for (int ctr = 0; ctr < count; ctr++)
        items.add(new Item(rand.int_range(0, distinct_keys), ctr));

    return items;
}

void shuffle(Gee.ArrayList<Item> items, uint32 seed) {
    Rand rand = new Rand.with_seed((int32) seed);
    for (int ctr = items.size - 1; ctr > 0; ctr--) {
        int other = rand.int_range(0, ctr + 1);
        Item tmp = items[ctr];
        items[ctr] = items[other];
        items[other] = tmp;
    }
}

Gee.ArrayList<Item> reference_order(Gee.ArrayList<Item> items, Comparator cmp) {
    Gee.ArrayList<Item> copy = new Gee.ArrayList<Item>();
    copy.add_all(items);
    copy.sort((a, b) => { return (int) cmp(a, b); });

    return copy;
}

void assert_same_order(SortedList<Item> list, Gee.ArrayList<Item> expected) {
    assert(list.size == expected.size);
    for (int ctr = 0; ctr < expected.size; ctr++)
        assert(list.get_at(ctr) == expected[ctr]);
}

void add_resort_tests() {
    Test.add_func("/sorted_list/resort", () => {
        foreach (int count in new int[] { 0, 1, 2, 3, 10, 257, 2000 }) {
            Gee.ArrayList<Item> items = make_items(count, 7);
            Gee.ArrayList<Item> expected = reference_order(items, item_comparator);

            // an unsorted list that gets a comparator
            SortedList<Item> list = new SortedList<Item>();
            list.add_all(items);
            list.resort(item_comparator);
            assert_same_order(list, expected);

            // a list that is already in order, and one in exactly the opposite order
            list.resort(item_comparator);
            assert_same_order(list, expected);
            list.resort(item_comparator_descending);
            Gee.ArrayList<Item> backwards = new Gee.ArrayList<Item>();
            for (int ctr = expected.size - 1; ctr >= 0; ctr--)
                backwards.add(expected[ctr]);
            assert_same_order(list, backwards);
        }
    });

    Test.add_func("/sorted_list/add_all_keeps_order", () => {
        Gee.ArrayList<Item> items = make_items(1500, 40);
        Gee.ArrayList<Item> expected = reference_order(items, item_comparator);

        // everything at once, in batches, one by one, and a batch added to a sorted list
        SortedList<Item> at_once = new SortedList<Item>(item_comparator);
        at_once.add_all(items);
        assert_same_order(at_once, expected);

        SortedList<Item> batches = new SortedList<Item>(item_comparator);
        for (int start = 0; start < items.size; start += 100)
            batches.add_all(items.slice(start, int.min(start + 100, items.size)));
        assert_same_order(batches, expected);

        SortedList<Item> one_by_one = new SortedList<Item>(item_comparator);
        foreach (Item item in items)
            one_by_one.add(item);
        assert_same_order(one_by_one, expected);

        SortedList<Item> tail = new SortedList<Item>(item_comparator);
        tail.add_all(items.slice(0, 1400));
        tail.add_all(items.slice(1400, 1500));
        assert_same_order(tail, expected);
    });
}

// Sorting moves items around as plain pointers; the sort must leave the references to every
// item exactly as they were.
void add_reference_tests() {
    Test.add_func("/sorted_list/reference_counts", () => {
        Gee.ArrayList<Item> items = make_items(3000, 11);
        shuffle(items, 9);
        uint[] before = new uint[items.size];
        for (int ctr = 0; ctr < items.size; ctr++)
            before[ctr] = items[ctr].ref_count;

        SortedList<Item> list = new SortedList<Item>();
        list.add_all(items);
        uint[] with_list = new uint[items.size];
        for (int ctr = 0; ctr < items.size; ctr++) {
            with_list[ctr] = items[ctr].ref_count;
            assert(with_list[ctr] == before[ctr] + 1);
        }

        // sort, sort again, sort the other way, add a batch to a sorted list, reverse
        list.resort(item_comparator);
        list.resort(item_comparator);
        list.resort(item_comparator_descending);
        list.resort(item_comparator);
        list.reverse();
        list.reverse();
        for (int ctr = 0; ctr < items.size; ctr++)
            assert(items[ctr].ref_count == with_list[ctr]);

        SortedList<Item> batches = new SortedList<Item>(item_comparator);
        batches.add_all(items.slice(0, 2000));
        batches.add_all(items.slice(2000, 3000));
        for (int ctr = 0; ctr < items.size; ctr++)
            assert(items[ctr].ref_count == with_list[ctr] + 1);

        // dropping the lists gives the references back
        list = null;
        batches = null;
        for (int ctr = 0; ctr < items.size; ctr++)
            assert(items[ctr].ref_count == before[ctr]);
    });
}

// Items with keys that are hard for a radix sort: negative, at both ends of the range of int64, and
// the same for all items, or for a few of them.
Gee.ArrayList<Item> make_extreme_items(int count, int style) {
    Rand rand = new Rand.with_seed(count * 31 + style);
    int64[] special = { int64.MIN, int64.MIN + 1, -65537, -65536, -1, 0, 1, 65535, 65536, int64.MAX - 1, int64.MAX };
    Gee.ArrayList<Item> items = new Gee.ArrayList<Item>();
    for (int ctr = 0; ctr < count; ctr++) {
        int64 key;
        switch (style) {
            case 0:
                key = special[rand.int_range(0, special.length)];
                break;
            case 1:
                key = 42;
                break;
            case 2:
                key = ((int64) rand.next_int() << 32) ^ (int64) rand.next_int();
                break;
            case 3:
                key = ctr;
                break;
            case 4:
                key = count - ctr;
                break;
            default:
                key = rand.int_range(-100, 100) * 1000003;
                break;
        }
        items.add(new Item(key, ctr));
    }

    return items;
}

void add_key_tests() {
    Test.add_func("/sorted_list/resort_by_key", () => {
        foreach (int style in new int[] { 0, 1, 2, 3, 4, 5 }) {
            foreach (int count in new int[] { 0, 1, 2, 5, 100, 3000 }) {
                Gee.ArrayList<Item> items = make_extreme_items(count, style);
                shuffle(items, (uint32) (style * 1000 + count));
                Gee.ArrayList<Item> ascending = reference_order(items, item_comparator);
                Gee.ArrayList<Item> descending = reference_order(items, item_comparator_descending);

                SortedList<Item> list = new SortedList<Item>();
                list.add_all(items);
                list.resort_by_key(item_comparator, item_key, false);
                assert_same_order(list, ascending);

                // sorted by key already, and then the other way
                list.resort_by_key(item_comparator, item_key, false);
                assert_same_order(list, ascending);
                list.resort_by_key(item_comparator_descending, item_key, true);
                assert_same_order(list, descending);
                list.resort_by_key(item_comparator, item_key, false);
                assert_same_order(list, ascending);

                // the same through the other sort
                SortedList<Item> merged = new SortedList<Item>();
                merged.add_all(items);
                merged.resort(item_comparator_descending);
                assert_same_order(merged, descending);
            }
        }
    });

    Test.add_func("/sorted_list/resort_by_key_reference_counts", () => {
        Gee.ArrayList<Item> items = make_extreme_items(2000, 2);
        uint[] before = new uint[items.size];
        for (int ctr = 0; ctr < items.size; ctr++)
            before[ctr] = items[ctr].ref_count;

        SortedList<Item> list = new SortedList<Item>();
        list.add_all(items);
        list.resort_by_key(item_comparator, item_key, false);
        list.resort_by_key(item_comparator_descending, item_key, true);
        list.resort_by_key(item_comparator, item_key, false);
        for (int ctr = 0; ctr < items.size; ctr++)
            assert(items[ctr].ref_count == before[ctr] + 1);

        list = null;
        for (int ctr = 0; ctr < items.size; ctr++)
            assert(items[ctr].ref_count == before[ctr]);
    });
}

void add_reverse_tests() {
    Test.add_func("/sorted_list/reverse", () => {
        foreach (int count in new int[] { 0, 1, 2, 3, 4, 257, 1000 }) {
            Gee.ArrayList<Item> items = make_items(count, 5);
            shuffle(items, 5);
            SortedList<Item> list = new SortedList<Item>(item_comparator);
            list.add_all(items);
            Gee.ArrayList<Item> ascending = reference_order(items, item_comparator);
            Gee.ArrayList<Item> descending = reference_order(items, item_comparator_descending);

            list.reverse();
            assert_same_order(list, descending);

            list.reverse();
            assert_same_order(list, ascending);
        }
    });
}

// SortedList searching and removal.

public class KeyedItem : Object {
    public int key;
    public int id;
    
    public KeyedItem(int key, int id) {
        this.key = key;
        this.id = id;
    }
}

// Items with the same key compare equal
int64 compare_keys(void *a, void *b) {
    return (int64) ((KeyedItem *) a)->key - (int64) ((KeyedItem *) b)->key;
}

int next_id = 0;

KeyedItem new_item(int key) {
    return new KeyedItem(key, next_id++);
}

SortedList<KeyedItem> make_list(int[] keys) {
    SortedList<KeyedItem> list = new SortedList<KeyedItem>(compare_keys);
    foreach (int key in keys)
        list.add(new_item(key));
    
    return list;
}

// index_of() and locate() for an item that is below, above or between the items of the list, or
// when the list is empty, must not read past either end
void test_search_bounds() {
    KeyedItem probe_low = new_item(-5);
    KeyedItem probe_high = new_item(1000);
    KeyedItem probe_between = new_item(5);
    
    SortedList<KeyedItem> empty = new SortedList<KeyedItem>(compare_keys);
    assert(empty.index_of(probe_low) == -1);
    assert(empty.locate(probe_low, false) == -1);
    
    SortedList<KeyedItem> one = make_list({ 10 });
    assert(one.index_of(probe_low) == -1);
    assert(one.index_of(probe_high) == -1);
    assert(one.index_of(one.get_at(0)) == 0);
    
    for (int count = 2; count <= 40; count++) {
        int[] keys = new int[count];
        for (int ctr = 0; ctr < count; ctr++)
            keys[ctr] = ctr * 10;
        SortedList<KeyedItem> list = make_list(keys);
        
        assert(list.index_of(probe_low) == -1);
        assert(list.index_of(probe_high) == -1);
        assert(list.index_of(probe_between) == -1);
        assert(list.locate(probe_high, false) == -1);
        
        for (int ctr = 0; ctr < count; ctr++) {
            assert(list.index_of(list.get_at(ctr)) == ctr);
            assert(list.locate(list.get_at(ctr), false) == ctr);
        }
    }
}

void check_ids(SortedList<KeyedItem> list, Gee.List<KeyedItem> expected, string what) {
    if (list.size != expected.size)
        error("%s: size %d, expected %d", what, list.size, expected.size);
    
    for (int ctr = 0; ctr < expected.size; ctr++) {
        if (list.get_at(ctr) != expected[ctr])
            error("%s: item %d is id %d, expected id %d", what, ctr, list.get_at(ctr).id, expected[ctr].id);
    }
}

// Items are removed one by one, in a random order, from a list in which many of them compare equal.
// What is left is compared with a plain list from which the same items were removed.
void test_remove_with_ties() {
    Rand rand = new Rand.with_seed(4711);
    
    foreach (int count in new int[] { 1, 2, 3, 10, 100, 500 }) {
        foreach (int key_range in new int[] { 1, 3, count, count * 10 }) {
            SortedList<KeyedItem> list = new SortedList<KeyedItem>(compare_keys);
            Gee.ArrayList<KeyedItem> mirror = new Gee.ArrayList<KeyedItem>();
            for (int ctr = 0; ctr < count; ctr++)
                list.add(new_item(rand.int_range(0, key_range)));
            for (int ctr = 0; ctr < list.size; ctr++)
                mirror.add(list.get_at(ctr));
            
            while (mirror.size > 0) {
                int victim = rand.int_range(0, mirror.size);
                KeyedItem item = mirror.remove_at(victim);
                assert(list.remove(item));
                check_ids(list, mirror, "remove with ties");
                // already gone
                assert(!list.remove(item));
            }
            
            assert(list.is_empty);
        }
    }
}

void test_remove_missing() {
    SortedList<KeyedItem> empty = new SortedList<KeyedItem>(compare_keys);
    assert(!empty.remove(new_item(1)));
    
    SortedList<KeyedItem> list = make_list({ 10, 20, 30 });
    // below, between and above the items, and equal to one of them but another object
    assert(!list.remove(new_item(0)));
    assert(!list.remove(new_item(25)));
    assert(!list.remove(new_item(99)));
    assert(!list.remove(new_item(20)));
    assert(list.size == 3);
}

// An item whose key changed is not where the Comparator would put it now, and has to be found
// anyway
void test_remove_altered() {
    for (int target = 0; target < 20; target++) {
        foreach (int new_key in new int[] { -100, 5, 95, 1000 }) {
            int[] keys = new int[20];
            for (int ctr = 0; ctr < 20; ctr++)
                keys[ctr] = ctr * 10;
            SortedList<KeyedItem> list = make_list(keys);
            KeyedItem altered = list.get_at(target);
            altered.key = new_key;
            
            assert(list.remove(altered));
            assert(list.size == 19);
            for (int ctr = 0; ctr < list.size; ctr++)
                assert(list.get_at(ctr) != altered);
        }
    }
}

void test_remove_all() {
    Rand rand = new Rand.with_seed(1234);
    
    foreach (int count in new int[] { 1, 5, 50, 400 }) {
        foreach (int victims in new int[] { 0, 1, 2, count / 2, count }) {
            SortedList<KeyedItem> list = new SortedList<KeyedItem>(compare_keys);
            for (int ctr = 0; ctr < count; ctr++)
                list.add(new_item(rand.int_range(0, count / 4 + 1)));
            
            Gee.ArrayList<KeyedItem> remaining = new Gee.ArrayList<KeyedItem>();
            for (int ctr = 0; ctr < list.size; ctr++)
                remaining.add(list.get_at(ctr));
            
            Gee.ArrayList<KeyedItem> removed = new Gee.ArrayList<KeyedItem>();
            for (int ctr = 0; ctr < victims && remaining.size > 0; ctr++)
                removed.add(remaining.remove_at(rand.int_range(0, remaining.size)));
            
            assert(list.remove_all(removed) == (removed.size > 0));
            check_ids(list, remaining, "remove_all");
        }
    }
    
    // the list's own view as the collection to remove
    SortedList<KeyedItem> list = make_list({ 1, 2, 3, 4 });
    assert(list.remove_all(list.read_only_view));
    assert(list.is_empty);
}

// Items whose keys changed are put where the Comparator puts them, one at a time for a few and in one pass for many,
// and the result says whether any moved
void test_resort_items() {
    Rand rand = new Rand.with_seed(77);
    
    foreach (int count in new int[] { 1, 6, 40, 300 }) {
        foreach (int altered_count in new int[] { 0, 1, 2, 4, 5, 9, count / 2, count }) {
            if (altered_count > count)
                continue;
            
            foreach (bool shift_all in new bool[] { false, true }) {
                // distinct keys, so every item has one place
                SortedList<KeyedItem> list = new SortedList<KeyedItem>(compare_keys);
                Gee.ArrayList<KeyedItem> items = new Gee.ArrayList<KeyedItem>();
                for (int ctr = 0; ctr < count; ctr++) {
                    KeyedItem item = new_item(ctr * 10);
                    items.add(item);
                    list.add(item);
                }
                
                Gee.ArrayList<KeyedItem> before = new Gee.ArrayList<KeyedItem>();
                before.add_all(items);
                
                // The altered items are the first ones. Every key is made a multiple of 1000 plus a number that is
                // another for each altered item, so no two keys are equal and every item has one place.
                Gee.ArrayList<KeyedItem> altered = new Gee.ArrayList<KeyedItem>();
                for (int ctr = 0; ctr < count; ctr++) {
                    KeyedItem item = items[ctr];
                    if (ctr < altered_count) {
                        int new_key = shift_all ? item.key + 3 : rand.int_range(0, count * 10);
                        item.key = new_key * 1000 + ctr + 1;
                        altered.add(item);
                    } else {
                        item.key = item.key * 1000;
                    }
                }
                
                Gee.ArrayList<KeyedItem> expected = new Gee.ArrayList<KeyedItem>();
                expected.add_all(items);
                expected.sort((a, b) => { return a.key - b.key; });
                
                bool order_changed = false;
                for (int ctr = 0; ctr < count; ctr++) {
                    if (expected[ctr] != before[ctr])
                        order_changed = true;
                }
                
                bool moved = list.resort_items(altered);
                if (moved != order_changed)
                    error("resort_items: count %d altered %d shift_all %s returned %s, order changed %s", count,
                        altered_count, shift_all.to_string(), moved.to_string(), order_changed.to_string());
                assert(list.size == count);
                for (int ctr = 0; ctr < count; ctr++)
                    assert(list.get_at(ctr) == expected[ctr]);
            }
        }
    }
}

// Without a comparator the list is not sorted, and items are found by looking at all of them
void test_remove_unsorted() {
    SortedList<KeyedItem> list = new SortedList<KeyedItem>();
    KeyedItem a = new_item(3);
    KeyedItem b = new_item(1);
    KeyedItem c = new_item(2);
    list.add(a);
    list.add(b);
    list.add(c);
    
    assert(list.remove(b));
    assert(!list.remove(b));
    assert(list.size == 2 && list.get_at(0) == a && list.get_at(1) == c);
    
    Gee.ArrayList<KeyedItem> both = new Gee.ArrayList<KeyedItem>();
    both.add(a);
    both.add(c);
    assert(list.remove_all(both));
    assert(list.is_empty);
}

// Searching for an item, and removing it, must not keep a reference on the items it compares with
void test_remove_reference_counts() {
    Rand rand = new Rand.with_seed(8);
    KeyedItem[] held = new KeyedItem[300];
    SortedList<KeyedItem> list = new SortedList<KeyedItem>(compare_keys);
    for (int ctr = 0; ctr < held.length; ctr++) {
        // many equal keys, so that the run of equal items is gone through too
        held[ctr] = new_item(rand.int_range(0, 40));
        list.add(held[ctr]);
    }
    
    // the array holds one reference, the list one
    for (int ctr = 0; ctr < held.length; ctr++)
        assert(held[ctr].ref_count == 2);
    
    // searches that find the item, and ones that do not
    for (int ctr = 0; ctr < held.length; ctr++) {
        assert(list.index_of(held[ctr]) >= 0);
        assert(list.locate(held[ctr], false) >= 0);
    }
    assert(!list.remove(new_item(1000)));
    assert(!list.remove(new_item(-5)));
    assert(!list.remove(new_item(20)));
    
    // an item that was altered after it was added is found by the scan
    held[7].key = 1000;
    assert(list.remove(held[7]));
    held[7].key = 7;
    
    // removing some, one by one and with remove_all
    for (int ctr = 0; ctr < 100; ctr++)
        assert(list.remove(held[ctr]) == (ctr != 7));
    Gee.ArrayList<KeyedItem> several = new Gee.ArrayList<KeyedItem>();
    for (int ctr = 100; ctr < 150; ctr++)
        several.add(held[ctr]);
    assert(list.remove_all(several));
    several = null;
    
    for (int ctr = 0; ctr < held.length; ctr++) {
        // the ones that were removed have the array's reference only
        int expected = (ctr < 150) ? 1 : 2;
        if (held[ctr].ref_count != expected)
            error("item %d has %u references, expected %d", ctr, held[ctr].ref_count, expected);
    }
    
    list = null;
    for (int ctr = 0; ctr < held.length; ctr++)
        assert(held[ctr].ref_count == 1);
}

void add_remove_tests() {
    Test.add_func("/sorted-list/search-bounds", test_search_bounds);
    Test.add_func("/sorted-list/remove-with-ties", test_remove_with_ties);
    Test.add_func("/sorted-list/remove-missing", test_remove_missing);
    Test.add_func("/sorted-list/remove-altered", test_remove_altered);
    Test.add_func("/sorted-list/remove-all", test_remove_all);
    Test.add_func("/sorted-list/resort-items", test_resort_items);
    Test.add_func("/sorted-list/remove-unsorted", test_remove_unsorted);
    Test.add_func("/sorted-list/remove-reference-counts", test_remove_reference_counts);
}

void main(string[] args) {
    Test.init(ref args);
    add_resort_tests();
    add_reverse_tests();
    add_reference_tests();
    add_key_tests();
    add_remove_tests();
    Test.run();
}
