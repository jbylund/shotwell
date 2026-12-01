/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// SortedList searching and removal.

public class Item : Object {
    public int key;
    public int id;
    
    public Item(int key, int id) {
        this.key = key;
        this.id = id;
    }
}

// Items with the same key compare equal
int64 compare_keys(void *a, void *b) {
    return (int64) ((Item *) a)->key - (int64) ((Item *) b)->key;
}

int next_id = 0;

Item new_item(int key) {
    return new Item(key, next_id++);
}

SortedList<Item> make_list(int[] keys) {
    SortedList<Item> list = new SortedList<Item>(compare_keys);
    foreach (int key in keys)
        list.add(new_item(key));
    
    return list;
}

// index_of() and locate() for an item that is below, above or between the items of the list, or
// when the list is empty, must not read past either end
void test_search_bounds() {
    Item probe_low = new_item(-5);
    Item probe_high = new_item(1000);
    Item probe_between = new_item(5);
    
    SortedList<Item> empty = new SortedList<Item>(compare_keys);
    assert(empty.index_of(probe_low) == -1);
    assert(empty.locate(probe_low, false) == -1);
    
    SortedList<Item> one = make_list({ 10 });
    assert(one.index_of(probe_low) == -1);
    assert(one.index_of(probe_high) == -1);
    assert(one.index_of(one.get_at(0)) == 0);
    
    for (int count = 2; count <= 40; count++) {
        int[] keys = new int[count];
        for (int ctr = 0; ctr < count; ctr++)
            keys[ctr] = ctr * 10;
        SortedList<Item> list = make_list(keys);
        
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

void check_ids(SortedList<Item> list, Gee.List<Item> expected, string what) {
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
            SortedList<Item> list = new SortedList<Item>(compare_keys);
            Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < count; ctr++)
                list.add(new_item(rand.int_range(0, key_range)));
            for (int ctr = 0; ctr < list.size; ctr++)
                mirror.add(list.get_at(ctr));
            
            while (mirror.size > 0) {
                int victim = rand.int_range(0, mirror.size);
                Item item = mirror.remove_at(victim);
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
    SortedList<Item> empty = new SortedList<Item>(compare_keys);
    assert(!empty.remove(new_item(1)));
    
    SortedList<Item> list = make_list({ 10, 20, 30 });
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
            SortedList<Item> list = make_list(keys);
            Item altered = list.get_at(target);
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
            SortedList<Item> list = new SortedList<Item>(compare_keys);
            for (int ctr = 0; ctr < count; ctr++)
                list.add(new_item(rand.int_range(0, count / 4 + 1)));
            
            Gee.ArrayList<Item> remaining = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < list.size; ctr++)
                remaining.add(list.get_at(ctr));
            
            Gee.ArrayList<Item> removed = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < victims && remaining.size > 0; ctr++)
                removed.add(remaining.remove_at(rand.int_range(0, remaining.size)));
            
            assert(list.remove_all(removed) == (removed.size > 0));
            check_ids(list, remaining, "remove_all");
        }
    }
    
    // the list's own view as the collection to remove
    SortedList<Item> list = make_list({ 1, 2, 3, 4 });
    assert(list.remove_all(list.read_only_view));
    assert(list.is_empty);
}

// Without a comparator the list is not sorted, and items are found by looking at all of them
void test_remove_unsorted() {
    SortedList<Item> list = new SortedList<Item>();
    Item a = new_item(3);
    Item b = new_item(1);
    Item c = new_item(2);
    list.add(a);
    list.add(b);
    list.add(c);
    
    assert(list.remove(b));
    assert(!list.remove(b));
    assert(list.size == 2 && list.get_at(0) == a && list.get_at(1) == c);
    
    Gee.ArrayList<Item> both = new Gee.ArrayList<Item>();
    both.add(a);
    both.add(c);
    assert(list.remove_all(both));
    assert(list.is_empty);
}

// Searching for an item, and removing it, must not keep a reference on the items it compares with
void test_remove_reference_counts() {
    Rand rand = new Rand.with_seed(8);
    Item[] held = new Item[300];
    SortedList<Item> list = new SortedList<Item>(compare_keys);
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
    Gee.ArrayList<Item> several = new Gee.ArrayList<Item>();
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

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/sorted-list/search-bounds", test_search_bounds);
    Test.add_func("/sorted-list/remove-with-ties", test_remove_with_ties);
    Test.add_func("/sorted-list/remove-missing", test_remove_missing);
    Test.add_func("/sorted-list/remove-altered", test_remove_altered);
    Test.add_func("/sorted-list/remove-all", test_remove_all);
    Test.add_func("/sorted-list/remove-unsorted", test_remove_unsorted);
    Test.add_func("/sorted-list/remove-reference-counts", test_remove_reference_counts);
    Test.run();
}
