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

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/sorted-list/search-bounds", test_search_bounds);
    Test.run();
}
