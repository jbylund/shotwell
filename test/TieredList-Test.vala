/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// TieredList against Gee.ArrayList: the same operations in the same places must give the same
// list, and every reference taken must be dropped.

public class Item : Object {
    public int id;
    // what the searches sort by
    public int key;
    
    public static int live = 0;
    
    public Item(int id) {
        this.id = id;
        live++;
    }
    
    ~Item() {
        live--;
    }
}

int next_id = 0;

Item new_item() {
    return new Item(next_id++);
}

void check_same(TieredList<Item> list, Gee.ArrayList<Item> mirror, string what) {
    if (list.size != mirror.size)
        error("%s: size %d, expected %d", what, list.size, mirror.size);
    
    for (int ctr = 0; ctr < mirror.size; ctr++) {
        if (list.get(ctr) != mirror[ctr])
            error("%s: item %d is id %d, expected id %d", what, ctr, list.get(ctr).id, mirror[ctr].id);
    }
}

enum Where { RANDOM, FRONT, BACK, NEAR_FRONT, NEAR_BACK, MIDDLE }

int pick(Rand rand, Where where, int upper) {
    // an index in 0 .. upper
    switch (where) {
        case Where.FRONT:
            return 0;
        case Where.BACK:
            return upper;
        case Where.NEAR_FRONT: {
            int step = rand.int_range(0, 4);
            return step < upper ? step : upper;
        }
        case Where.NEAR_BACK: {
            int back = rand.int_range(0, 4);
            return upper - back > 0 ? upper - back : 0;
        }
        case Where.MIDDLE:
            return upper / 2;
        default:
            return rand.int_range(0, upper + 1);
    }
}

// width_bits 1 (leaves of 2 items, 8 in all) up to 3 (512 in all), so that the tree is full,
// grows and wraps around many times
void run_mixed(int width_bits, int operations, Where where, int insert_percent, int target_size) {
    Rand rand = new Rand.with_seed(width_bits * 1000 + operations + where);
    TieredList<Item> list = new TieredList<Item>.with_width_bits(width_bits);
    Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
    
    for (int op = 0; op < operations; op++) {
        // above target_size removes get likelier, below it inserts
        int percent = mirror.size < target_size ? insert_percent : 100 - insert_percent;
        if (mirror.size == 0 || rand.int_range(0, 100) < percent) {
            int index = pick(rand, where, mirror.size);
            Item item = new_item();
            list.insert(index, item);
            mirror.insert(index, item);
        } else {
            int index = pick(rand, where, mirror.size - 1);
            Item removed = list.remove_at(index);
            Item expected = mirror.remove_at(index);
            if (removed != expected)
                error("remove_at(%d): id %d, expected id %d", index, removed.id, expected.id);
        }
        
        if (op % 7 == 0 || mirror.size < 20)
            check_same(list, mirror, "mixed");
    }
    
    check_same(list, mirror, "mixed end");
}

void test_mixed() {
    foreach (Where where in new Where[] { Where.RANDOM, Where.FRONT, Where.BACK, Where.NEAR_FRONT,
        Where.NEAR_BACK, Where.MIDDLE }) {
        for (int bits = 1; bits <= 3; bits++) {
            int cap = 1 << (bits * 3);
            // stays well under the capacity, hovers around it, and keeps growing
            run_mixed(bits, 3000, where, 50, cap / 2);
            run_mixed(bits, 3000, where, 55, cap);
            run_mixed(bits, 3000, where, 80, cap * 4);
        }
    }
}

void test_fill_and_empty() {
    foreach (Where where in new Where[] { Where.RANDOM, Where.FRONT, Where.BACK }) {
        Rand rand = new Rand.with_seed(99);
        TieredList<Item> list = new TieredList<Item>.with_width_bits(2);
        Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
        
        for (int ctr = 0; ctr < 700; ctr++) {
            int index = pick(rand, where, mirror.size);
            Item item = new_item();
            list.insert(index, item);
            mirror.insert(index, item);
        }
        check_same(list, mirror, "filled");
        
        while (mirror.size > 0) {
            int index = pick(rand, where, mirror.size - 1);
            assert(list.remove_at(index) == mirror.remove_at(index));
            if (mirror.size % 5 == 0)
                check_same(list, mirror, "emptying");
        }
        
        assert(list.is_empty);
        // and it works again
        Item item = new_item();
        list.add(item);
        assert(list.get(0) == item);
    }
}

void test_nulls_and_clear() {
    TieredList<Item?> list = new TieredList<Item?>.with_width_bits(2);
    for (int ctr = 0; ctr < 100; ctr++)
        list.add(ctr % 3 == 0 ? null : new_item());
    for (int ctr = 0; ctr < 100; ctr++)
        assert((list.get(ctr) == null) == (ctr % 3 == 0));
    
    list.clear();
    assert(list.size == 0);
    list.add(new_item());
    assert(list.size == 1);
}

// Items are freed when the list drops them, with every reference counted once
void test_reference_counts() {
    int before = Item.live;
    TieredList<Item> list = new TieredList<Item>.with_width_bits(2);
    Rand rand = new Rand.with_seed(5);
    
    for (int ctr = 0; ctr < 300; ctr++)
        list.insert(rand.int_range(0, list.size + 1), new_item());
    assert(Item.live == before + 300);
    
    // an item taken out is alive while the caller holds it, and gone after
    for (int ctr = 0; ctr < 100; ctr++) {
        Item removed = list.remove_at(rand.int_range(0, list.size));
        assert(removed.ref_count == 1);
        assert(Item.live == before + 300 - ctr);
        removed = null;
    }
    assert(Item.live == before + 200);
    
    for (int ctr = 0; ctr < list.size; ctr++) {
        Item item = list.get(ctr);
        // the list's reference and the one just taken
        assert(item.ref_count == 2);
    }
    
    // growing moves the items without keeping or losing any reference
    for (int ctr = 0; ctr < 600; ctr++)
        list.add(new_item());
    assert(Item.live == before + 800);
    for (int ctr = 0; ctr < list.size; ctr++)
        assert(list.get(ctr).ref_count == 2);
    
    list.clear();
    assert(Item.live == before);
    
    list.add(new_item());
    list = null;
    assert(Item.live == before);
}

// What the Gee interfaces do, against Gee.ArrayList
void test_gee_interface() {
    Rand rand = new Rand.with_seed(31);
    TieredList<Item> list = new TieredList<Item>.with_width_bits(2);
    Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
    
    for (int round = 0; round < 60; round++) {
        // grow, past the first capacity of 64
        for (int ctr = 0; ctr < 10; ctr++) {
            Item item = new_item();
            int index = rand.int_range(0, mirror.size + 1);
            list.insert(index, item);
            mirror.insert(index, item);
        }
        
        // set
        Item replacement = new_item();
        int at = rand.int_range(0, mirror.size);
        list.set(at, replacement);
        mirror.set(at, replacement);
        
        // index_of and contains, for items in and not in the list
        Item probe = mirror[rand.int_range(0, mirror.size)];
        assert(list.index_of(probe) == mirror.index_of(probe));
        assert(list.contains(probe));
        assert(!list.contains(new_item()));
        assert(list.index_of(new_item()) == -1);
        
        // iterator and foreach
        int position = 0;
        foreach (Item item in list)
            assert(item == mirror[position++]);
        assert(position == mirror.size);
        position = 0;
        list.foreach((item) => {
            assert(item == mirror[position++]);
            return true;
        });
        position = 0;
        list.foreach((item) => {
            position++;
            return position < 5;
        });
        assert(position == 5 || mirror.size < 5);
        
        // to_array, slice, read_only_view
        Item[] array = list.to_array();
        assert(array.length == mirror.size);
        for (int ctr = 0; ctr < array.length; ctr++)
            assert(array[ctr] == mirror[ctr]);
        
        int start = rand.int_range(0, mirror.size + 1);
        int stop = rand.int_range(start, mirror.size + 1);
        Gee.List<Item> slice = list.slice(start, stop);
        Gee.List<Item> expected = mirror.slice(start, stop);
        assert(slice.size == expected.size);
        for (int ctr = 0; ctr < slice.size; ctr++)
            assert(slice[ctr] == expected[ctr]);
        
        Gee.List<Item> view = list.read_only_view;
        assert(view.size == mirror.size);
        assert(view.read_only);
        for (int ctr = 0; ctr < mirror.size; ctr += 7)
            assert(view[ctr] == mirror[ctr]);
        
        // remove(item), remove_all, retain_all, add_all
        Item gone = mirror[rand.int_range(0, mirror.size)];
        assert(list.remove(gone));
        assert(mirror.remove(gone));
        assert(!list.remove(gone));
        
        Gee.ArrayList<Item> several = new Gee.ArrayList<Item>();
        for (int ctr = 0; ctr < 3; ctr++)
            several.add(mirror[rand.int_range(0, mirror.size)]);
        assert(list.remove_all(several));
        mirror.remove_all(several);
        
        Gee.ArrayList<Item> more = new Gee.ArrayList<Item>();
        for (int ctr = 0; ctr < 4; ctr++)
            more.add(new_item());
        assert(list.add_all(more));
        mirror.add_all(more);
        
        check_same(list, mirror, "gee interface");
    }
    
    // retain_all keeps the items that are in both
    Gee.ArrayList<Item> keep = new Gee.ArrayList<Item>();
    for (int ctr = 0; ctr < mirror.size; ctr += 3)
        keep.add(mirror[ctr]);
    assert(list.retain_all(keep));
    mirror.retain_all(keep);
    check_same(list, mirror, "retain_all");
}

// A ListIterator: the same steps on a Gee.ArrayList and a TieredList must end the same
void test_list_iterator() {
    Rand rand = new Rand.with_seed(77);
    TieredList<Item> list = new TieredList<Item>.with_width_bits(2);
    Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
    for (int ctr = 0; ctr < 100; ctr++) {
        Item item = new_item();
        list.add(item);
        mirror.add(item);
    }
    
    Gee.ListIterator<Item> a = list.list_iterator();
    Gee.ListIterator<Item> b = mirror.list_iterator();
    for (int step = 0; step < 400; step++) {
        int action = rand.int_range(0, 6);
        switch (action) {
            case 0:
            case 1:
                assert(a.has_next() == b.has_next());
                if (a.has_next()) {
                    assert(a.next() && b.next());
                    assert(a.get() == b.get());
                    assert(a.index() == b.index());
                }
                break;
            case 2:
                if (a.valid && b.valid) {
                    a.remove();
                    b.remove();
                }
                break;
            case 3:
                if (a.valid && b.valid) {
                    Item item = new_item();
                    a.set(item);
                    b.set(item);
                }
                break;
            case 4: {
                Item item = new_item();
                if (a.valid && b.valid) {
                    a.add(item);
                    b.add(item);
                }
                break;
            }
            default:
                if (a is Gee.BidirIterator<Item> && b is Gee.BidirIterator<Item>) {
                    Gee.BidirIterator<Item> pa = (Gee.BidirIterator<Item>) a;
                    Gee.BidirIterator<Item> pb = (Gee.BidirIterator<Item>) b;
                    assert(pa.has_previous() == pb.has_previous());
                    if (pa.has_previous()) {
                        assert(pa.previous() && pb.previous());
                        assert(pa.get() == pb.get());
                    }
                }
                break;
        }
        
        check_same(list, mirror, "list iterator");
    }
}

// Runs of items in and out in one go, for lengths from one item to more than the whole tree holds
// (which grows it), at the front, in the middle and at the back
void test_runs() {
    Rand rand = new Rand.with_seed(2024);
    for (int bits = 1; bits <= 3; bits++) {
        int cap = 1 << (bits * 3);
        for (int trial = 0; trial < 400; trial++) {
            TieredList<Item> list = new TieredList<Item>.with_width_bits(bits);
            Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
            int start_size = rand.int_range(0, cap);
            for (int ctr = 0; ctr < start_size; ctr++) {
                Item item = new_item();
                list.add(item);
                mirror.add(item);
            }
            // sometimes with the tree wrapped around
            for (int ctr = rand.int_range(0, 6); ctr > 0 && mirror.size > 0; ctr--) {
                Item moved = list.remove_at(0);
                assert(moved == mirror.remove_at(0));
                list.add(moved);
                mirror.add(moved);
            }
            
            for (int step = 0; step < 6; step++) {
                int index = pick(rand, (Where) rand.int_range(0, 6), mirror.size);
                // up to a few times the width, up to more than the capacity
                int max_length = rand.boolean() ? (1 << bits) * 3 : cap + cap / 2;
                int length = rand.int_range(1, max_length + 1);
                
                Gee.ArrayList<Item> added = new Gee.ArrayList<Item>();
                for (int ctr = 0; ctr < length; ctr++)
                    added.add(new_item());
                list.insert_all_at(index, added);
                mirror.insert_all(index, added);
                check_same(list, mirror, "insert_all_at");
                
                if (mirror.size > 0) {
                    int from = pick(rand, (Where) rand.int_range(0, 6), mirror.size - 1);
                    int take = rand.int_range(0, int.min(mirror.size - from, max_length) + 1);
                    list.remove_range(from, take);
                    for (int ctr = 0; ctr < take; ctr++)
                        mirror.remove_at(from);
                    check_same(list, mirror, "remove_range");
                }
            }
        }
    }
}

// The same items in many places at once, and many places out at once
void test_scattered() {
    Rand rand = new Rand.with_seed(808);
    for (int bits = 1; bits <= 3; bits++) {
        int cap = 1 << (bits * 3);
        foreach (int density in new int[] { 1, 3, 10, 40, 100 }) {
            for (int trial = 0; trial < 60; trial++) {
                TieredList<Item> list = new TieredList<Item>.with_width_bits(bits);
                Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
                int start_size = rand.int_range(0, cap * 2);
                for (int ctr = 0; ctr < start_size; ctr++) {
                    Item item = new_item();
                    list.add(item);
                    mirror.add(item);
                }
                
                // density is the percentage of the list that is added: 1 to 100
                int total = start_size * density / 100 + rand.int_range(0, 3);
                int[] positions = new int[total];
                for (int ctr = 0; ctr < total; ctr++) {
                    // clustered a part of the time, so that there are equal positions
                    positions[ctr] = rand.int_range(0, 4) == 0 && ctr > 0 ? positions[ctr - 1]
                        : rand.int_range(0, start_size + 1);
                }
                // sort
                for (int ctr = 1; ctr < total; ctr++) {
                    int moving = positions[ctr];
                    int pos = ctr;
                    while (pos > 0 && positions[pos - 1] > moving) {
                        positions[pos] = positions[pos - 1];
                        pos--;
                    }
                    positions[pos] = moving;
                }
                
                Gee.ArrayList<Item> added = new Gee.ArrayList<Item>();
                for (int ctr = 0; ctr < total; ctr++)
                    added.add(new_item());
                list.insert_many(positions, added);
                
                // the expected: from the back, so the positions stay valid
                for (int ctr = total - 1; ctr >= 0; ctr--) {
                    // equal positions: the later one is inserted first, at the same place, which
                    // puts it after the earlier ones
                    mirror.insert(positions[ctr], added[ctr]);
                }
                check_same(list, mirror, "insert_many");
                
                // remove some of them, in runs and singly
                int[] picked = new int[mirror.size];
                int picked_count = 0;
                int percent = density;
                for (int ctr = 0; ctr < mirror.size; ctr++) {
                    bool in_run = picked_count > 0 && picked[picked_count - 1] == ctr - 1 && rand.int_range(0, 3) > 0;
                    if (in_run || rand.int_range(0, 100) < percent)
                        picked[picked_count++] = ctr;
                }
                int[] indexes = picked[0 : picked_count];
                list.remove_indexes(indexes);
                for (int ctr = picked_count - 1; ctr >= 0; ctr--)
                    mirror.remove_at(indexes[ctr]);
                check_same(list, mirror, "remove_indexes");
            }
        }
    }
}

// The references of items put in and taken out in batches
void test_batch_reference_counts() {
    int before = Item.live;
    Rand rand = new Rand.with_seed(3);
    TieredList<Item> list = new TieredList<Item>.with_width_bits(2);
    
    for (int round = 0; round < 40; round++) {
        int total = rand.int_range(1, 120);
        int[] positions = new int[total];
        Gee.ArrayList<Item> added = new Gee.ArrayList<Item>();
        for (int ctr = 0; ctr < total; ctr++) {
            positions[ctr] = list.size == 0 ? 0 : rand.int_range(0, list.size + 1);
            added.add(new_item());
        }
        for (int ctr = 1; ctr < total; ctr++) {
            int moving = positions[ctr];
            int pos = ctr;
            while (pos > 0 && positions[pos - 1] > moving) {
                positions[pos] = positions[pos - 1];
                pos--;
            }
            positions[pos] = moving;
        }
        int expected_live = Item.live;
        list.insert_many(positions, added);
        assert(Item.live == expected_live);
        for (int ctr = 0; ctr < list.size; ctr++)
            assert(list.get(ctr).ref_count == (added.contains(list.get(ctr)) ? 3 : 2));
        added = null;
        
        int[] gone = new int[list.size / 3];
        for (int ctr = 0; ctr < gone.length; ctr++)
            gone[ctr] = ctr * 3 + rand.int_range(0, 3);
        list.remove_indexes(gone);
        assert(Item.live == before + list.size);
        
        list.remove_range(0, list.size / 4);
        assert(Item.live == before + list.size);
    }
    
    list = null;
    assert(Item.live == before);
}

// foreach() goes through the leaves, and where a leaf ends depends on the offsets of the nodes
// above it, which are not multiples of the width once items have been put in at the front
void test_foreach_offsets() {
    for (int bits = 1; bits <= 3; bits++) {
        int cap = 1 << (bits * 3);
        for (int count = 0; count <= cap; count++) {
            TieredList<Item> list = new TieredList<Item>.with_width_bits(bits);
            for (int ctr = 0; ctr < count; ctr++)
                list.insert(ctr / 2, new_item());
            
            int position = 0;
            list.foreach((item) => {
                assert(item == list.get(position++));
                return true;
            });
            assert(position == count);
            
            // and it stops when asked
            int seen = 0;
            assert(list.foreach((item) => { return ++seen < 3; }) == (count < 3));
            assert(seen == int.min(count, 3));
        }
    }
}

// Items that are not objects: a string is copied when it goes in and freed when it is dropped, an
// int is the value itself.  The list moves the pointers as Gee.ArrayList does.
void test_other_types() {
    Rand rand = new Rand.with_seed(66);
    TieredList<string> strings = new TieredList<string>.with_width_bits(2);
    Gee.ArrayList<string> string_mirror = new Gee.ArrayList<string>();
    TieredList<int> ints = new TieredList<int>.with_width_bits(2);
    Gee.ArrayList<int> int_mirror = new Gee.ArrayList<int>();
    
    for (int op = 0; op < 4000; op++) {
        if (string_mirror.size == 0 || rand.int_range(0, 100) < (string_mirror.size < 150 ? 60 : 40)) {
            int index = rand.int_range(0, string_mirror.size + 1);
            string text = "item %d".printf(op);
            strings.insert(index, text);
            string_mirror.insert(index, text);
            ints.insert(index, op);
            int_mirror.insert(index, op);
        } else {
            int index = rand.int_range(0, string_mirror.size);
            assert(strings.remove_at(index) == string_mirror.remove_at(index));
            assert(ints.remove_at(index) == int_mirror.remove_at(index));
        }
        
        if (op % 11 == 0) {
            assert(strings.size == string_mirror.size && ints.size == int_mirror.size);
            for (int ctr = 0; ctr < string_mirror.size; ctr++) {
                assert(strings.get(ctr) == string_mirror[ctr]);
                assert(ints.get(ctr) == int_mirror[ctr]);
            }
        }
    }
    
    // batches too
    Gee.ArrayList<string> more = new Gee.ArrayList<string>();
    for (int ctr = 0; ctr < 90; ctr++)
        more.add("more %d".printf(ctr));
    strings.insert_all_at(strings.size / 3, more);
    string_mirror.insert_all(string_mirror.size / 3, more);
    strings.remove_range(5, 40);
    for (int ctr = 0; ctr < 40; ctr++)
        string_mirror.remove_at(5);
    assert(strings.size == string_mirror.size);
    for (int ctr = 0; ctr < string_mirror.size; ctr++)
        assert(strings.get(ctr) == string_mirror[ctr]);
}

// The layouts a list can take: one leaf while it is small, then a tree of two levels, then of
// three, whose leaves are as wide as the nodes or of a width of their own.  Small widths, so that
// every change of layout happens with a few hundred items.
const int[] LAYOUTS = {
    // flat_bits, short_bits, leaf_bits, start_bits
    3, 0, 0, 1,
    4, 0, 2, 1,
    2, 0, 3, 1,
    0, 0, 1, 1,
    0, 0, 3, 2,
    6, 0, 0, 2,
    5, 0, 1, 3,
    3, 7, 0, 1,
    0, 6, 0, 1,
    4, 8, 2, 1
};

const int LAYOUT_FIELDS = 4;

TieredList<Item> new_layout(int layout) {
    return new TieredList<Item>.with_layout(LAYOUTS[layout * 4], LAYOUTS[layout * 4 + 1],
        LAYOUTS[layout * 4 + 2], LAYOUTS[layout * 4 + 3]);
}

int[] sorted_positions(Rand rand, int total, int upper) {
    int[] positions = new int[total];
    for (int ctr = 0; ctr < total; ctr++) {
        positions[ctr] = rand.int_range(0, 4) == 0 && ctr > 0 ? positions[ctr - 1]
            : rand.int_range(0, upper + 1);
    }
    for (int ctr = 1; ctr < total; ctr++) {
        int moving = positions[ctr];
        int pos = ctr;
        while (pos > 0 && positions[pos - 1] > moving) {
            positions[pos] = positions[pos - 1];
            pos--;
        }
        positions[pos] = moving;
    }
    
    return positions;
}

// Every operation, in every layout, against Gee.ArrayList, while the list grows through its
// layouts and shrinks again
void test_layouts() {
    int before = Item.live;
    for (int layout = 0; layout < LAYOUTS.length / LAYOUT_FIELDS; layout++) {
        Rand rand = new Rand.with_seed(4000 + layout);
        TieredList<Item> list = new_layout(layout);
        Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
        
        for (int op = 0; op < 6000; op++) {
            // up to about 1,500 items, then down
            int target = (op < 4000) ? 1500 : 0;
            int kind = rand.int_range(0, 100);
            if (kind < 60) {
                bool insert = mirror.size == 0 || (mirror.size < target ? rand.int_range(0, 100) < 70
                    : rand.int_range(0, 100) < 30);
                if (insert) {
                    int index = pick(rand, (Where) rand.int_range(0, 6), mirror.size);
                    Item item = new_item();
                    list.insert(index, item);
                    mirror.insert(index, item);
                } else {
                    int index = pick(rand, (Where) rand.int_range(0, 6), mirror.size - 1);
                    Item removed = list.remove_at(index);
                    if (removed != mirror.remove_at(index))
                        error("layout %d: remove_at(%d)", layout, index);
                }
            } else if (kind < 70) {
                int total = rand.int_range(1, mirror.size < 8 ? 12 : mirror.size / 4);
                int[] positions = sorted_positions(rand, total, mirror.size);
                Gee.ArrayList<Item> added = new Gee.ArrayList<Item>();
                for (int ctr = 0; ctr < total; ctr++)
                    added.add(new_item());
                list.insert_many(positions, added);
                for (int ctr = total - 1; ctr >= 0; ctr--)
                    mirror.insert(positions[ctr], added[ctr]);
                check_same(list, mirror, "layout insert_many");
            } else if (kind < 80 && mirror.size > 0) {
                int percent = rand.int_range(1, op < 4000 ? 20 : 60);
                int[] picked = new int[mirror.size];
                int picked_count = 0;
                for (int ctr = 0; ctr < mirror.size; ctr++) {
                    bool in_run = picked_count > 0 && picked[picked_count - 1] == ctr - 1
                        && rand.int_range(0, 3) > 0;
                    if (in_run || rand.int_range(0, 100) < percent)
                        picked[picked_count++] = ctr;
                }
                int[] indexes = picked[0 : picked_count];
                list.remove_indexes(indexes);
                for (int ctr = picked_count - 1; ctr >= 0; ctr--)
                    mirror.remove_at(indexes[ctr]);
                check_same(list, mirror, "layout remove_indexes");
            } else if (kind < 88) {
                int index = pick(rand, (Where) rand.int_range(0, 6), mirror.size);
                int length = rand.int_range(1, 40);
                Gee.ArrayList<Item> added = new Gee.ArrayList<Item>();
                for (int ctr = 0; ctr < length; ctr++)
                    added.add(new_item());
                list.insert_all_at(index, added);
                mirror.insert_all(index, added);
            } else if (kind < 96 && mirror.size > 0) {
                int from = pick(rand, (Where) rand.int_range(0, 6), mirror.size - 1);
                int take = rand.int_range(0, int.min(mirror.size - from, 60) + 1);
                list.remove_range(from, take);
                for (int ctr = 0; ctr < take; ctr++)
                    mirror.remove_at(from);
            } else if (mirror.size > 0) {
                Item item = mirror[rand.int_range(0, mirror.size)];
                if (list.index_of(item) != mirror.index_of(item))
                    error("layout %d: index_of", layout);
                int position = 0;
                foreach (Item seen in list)
                    assert(seen == mirror[position++]);
                position = 0;
                list.foreach((seen) => {
                    assert(seen == mirror[position++]);
                    return true;
                });
                assert(position == mirror.size);
            }
            
            if (op % 13 == 0)
                check_same(list, mirror, "layout");
        }
        check_same(list, mirror, "layout end");
        
        list.clear();
        mirror.clear();
        for (int ctr = 0; ctr < 50; ctr++) {
            Item item = new_item();
            list.add(item);
            mirror.add(item);
        }
        check_same(list, mirror, "layout after clear");
    }
    assert(Item.live == before);
}

int64 key_cmp(void *a, void *b) {
    return ((Item *) a)->key - ((Item *) b)->key;
}

Item keyed(int key) {
    Item item = new_item();
    item.key = key;
    
    return item;
}

// The first position from low on whose key is greater, in the mirror
int expected_upper_bound(Gee.ArrayList<Item> mirror, int key, int low) {
    int position = low;
    while (position < mirror.size && mirror[position].key <= key)
        position++;
    
    return position;
}

// A sorted list in every layout, with keys that repeat, built from both ends so that the offsets
// wrap, and changed between the searches
TieredList<Item>[] sorted_lists() {
    TieredList<Item>[] lists = {};
    for (int layout = 0; layout < LAYOUTS.length / LAYOUT_FIELDS; layout++)
        lists += new_layout(layout);
    lists += new TieredList<Item>.with_width_bits(1);
    lists += new TieredList<Item>.with_width_bits(2);
    lists += new TieredList<Item>();
    
    return lists;
}

// add_all(items) puts the items after the last, in the order given, and says whether there were any.
// In every layout, onto lists of every size from empty, with few items and with many, against Gee.ArrayList
void test_add_all() {
    int before = Item.live;
    for (int layout = 0; layout < LAYOUTS.length / LAYOUT_FIELDS; layout++) {
        Rand rand = new Rand.with_seed(8000 + layout);
        TieredList<Item> list = new_layout(layout);
        Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
        for (int round = 0; round < 30; round++) {
            int total;
            switch (round % 3) {
                case 0:
                    total = rand.int_range(0, 4);
                    break;
                case 1:
                    total = rand.int_range(0, 60);
                    break;
                default:
                    total = rand.int_range(0, 1500);
                    break;
            }
            Gee.ArrayList<Item> items = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < total; ctr++)
                items.add(new_item());
            
            if (list.add_all(items) != (total > 0))
                error("layout %d, round %d: add_all said %s", layout, round, (total == 0).to_string());
            mirror.add_all(items);
            check_same(list, mirror, "add_all");
        }
    }
    
    if (Item.live != before)
        error("add_all: %d items still alive", Item.live - before);
}

// remove_all(entries) removes, for each entry, the first item of the list that is the entry, as
// remove() does for each of them: an entry may repeat, and may not be in the list.  In every layout,
// with few entries and with many, against Gee.ArrayList
void test_remove_all() {
    int before = Item.live;
    for (int layout = 0; layout < LAYOUTS.length / LAYOUT_FIELDS; layout++) {
        Rand rand = new Rand.with_seed(7000 + layout);
        TieredList<Item> list = new_layout(layout);
        Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
        for (int round = 0; round < 30; round++) {
            int added = rand.int_range(0, 400);
            for (int ctr = 0; ctr < added; ctr++) {
                Item item = new_item();
                list.add(item);
                mirror.add(item);
            }
            
            // few entries (a search for each), about where one pass begins, and many
            int entries_total;
            switch (round % 4) {
                case 0:
                    entries_total = rand.int_range(0, 4);
                    break;
                case 1:
                    entries_total = rand.int_range(28, 37);
                    break;
                default:
                    entries_total = rand.int_range(0, mirror.size + 10);
                    break;
            }
            Gee.ArrayList<Item> entries = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < entries_total; ctr++) {
                if (mirror.size > 0 && rand.int_range(0, 10) > 0)
                    entries.add(mirror[rand.int_range(0, mirror.size)]);
                else
                    entries.add(new_item());
            }
            
            bool expected = false;
            foreach (Item entry in entries) {
                if (mirror.remove(entry))
                    expected = true;
            }
            
            if (list.remove_all(entries) != expected)
                error("layout %d, round %d: remove_all said %s", layout, round, (!expected).to_string());
            check_same(list, mirror, "remove_all");
        }
        
        // all of it, and what is left of an empty list
        Gee.ArrayList<Item> everything = new Gee.ArrayList<Item>();
        everything.add_all(mirror);
        assert(list.remove_all(everything) == (mirror.size > 0));
        mirror.clear();
        check_same(list, mirror, "remove_all of everything");
        assert(!list.remove_all(everything));
    }
    
    assert(Item.live == before);
}

void test_upper_bound() {
    TieredList<Item>[] lists = sorted_lists();
    for (int which = 0; which < lists.length; which++) {
        TieredList<Item> list = lists[which];
        Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
        Rand rand = new Rand.with_seed(600 + which);
        for (int round = 0; round < 300; round++) {
            // a few changes, kept sorted: in at the place of the key, or out anywhere
            for (int change = rand.int_range(0, 8); change > 0; change--) {
                if (mirror.size < 20 || rand.int_range(0, 100) < (round < 200 ? 75 : 30)) {
                    Item item = keyed(rand.int_range(0, 400));
                    int at = expected_upper_bound(mirror, item.key, 0);
                    list.insert(at, item);
                    mirror.insert(at, item);
                } else {
                    int at = rand.int_range(0, mirror.size);
                    list.remove_at(at);
                    mirror.remove_at(at);
                }
            }
            
            for (int search = 0; search < 20; search++) {
                Item probe = keyed(rand.int_range(-2, 403));
                int low = rand.int_range(0, 3) == 0 ? 0 : rand.int_range(0, mirror.size + 1);
                int found = list.upper_bound(probe, key_cmp, low);
                int expected = expected_upper_bound(mirror, probe.key, low);
                if (found != expected) {
                    error("list %d, size %d: upper_bound(%d, low %d) is %d, expected %d", which,
                        mirror.size, probe.key, low, found, expected);
                }
            }
        }
        check_same(list, mirror, "upper_bound");
    }
}

// A sorted batch into a sorted list in one go, against an insert of each in the mirror; and the
// references it takes
void test_insert_sorted() {
    int before = Item.live;
    TieredList<Item>[] lists = sorted_lists();
    for (int which = 0; which < lists.length; which++) {
        TieredList<Item> list = lists[which];
        Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
        Rand rand = new Rand.with_seed(800 + which);
        for (int round = 0; round < 150; round++) {
            // sometimes all after the list, sometimes all before it, mostly anywhere
            int kind = rand.int_range(0, 6);
            int lowest = (kind == 0) ? 400 : -50;
            int highest = (kind == 1) ? -1 : (kind == 0 ? 450 : 403);
            int total = rand.int_range(0, round < 100 ? 40 : 4);
            int[] keys = new int[total];
            for (int ctr = 0; ctr < total; ctr++)
                keys[ctr] = rand.int_range(0, 3) == 0 && ctr > 0 ? keys[ctr - 1] : rand.int_range(lowest, highest + 1);
            for (int i = 1; i < total; i++) {
                int key = keys[i];
                int j = i - 1;
                while (j >= 0 && keys[j] > key) {
                    keys[j + 1] = keys[j];
                    j--;
                }
                keys[j + 1] = key;
            }
            Item[] batch = new Item[total];
            for (int ctr = 0; ctr < total; ctr++)
                batch[ctr] = keyed(keys[ctr]);
            
            list.insert_sorted(batch, key_cmp);
            // each after the equal ones, the list's and the batch's before it
            for (int ctr = 0; ctr < total; ctr++)
                mirror.insert(expected_upper_bound(mirror, keys[ctr], 0), batch[ctr]);
            check_same(list, mirror, "insert_sorted");
            // the list's, the mirror's and the batch's
            for (int ctr = 0; ctr < total; ctr++)
                assert(batch[ctr].ref_count == 3);
            
            // and some out, so that it does not only grow
            if (mirror.size > 300) {
                int[] gone = new int[mirror.size / 3];
                for (int ctr = 0; ctr < gone.length; ctr++)
                    gone[ctr] = ctr * 3 + rand.int_range(0, 3);
                list.remove_indexes(gone);
                for (int ctr = gone.length - 1; ctr >= 0; ctr--)
                    mirror.remove_at(gone[ctr]);
            }
        }
    }
    lists = null;
    assert(Item.live == before);
}

void bench() {
    Rand rand = new Rand.with_seed(7);
    print("\n%10s %-14s %12s %12s\n", "items", "operation", "Gee us/op", "Tiered us/op");
    foreach (int n in new int[] { 10000, 100000, 1000000, 4000000 }) {
        Gee.ArrayList<Item> gee = new Gee.ArrayList<Item>();
        TieredList<Item> tiered = new TieredList<Item>();
        for (int ctr = 0; ctr < n; ctr++) {
            Item item = new Item(ctr);
            gee.add(item);
            tiered.add(item);
        }
        
        string[] names = { "get", "insert random", "insert front", "insert back", "remove random",
            "remove front" };
        for (int which = 0; which < names.length; which++) {
            // fewer operations where one is slow
            int ops = (which == 0) ? 200000 : (n >= 1000000 ? 200 : 2000);
            int[] indexes = new int[ops];
            for (int ctr = 0; ctr < ops; ctr++)
                indexes[ctr] = rand.int_range(0, n - 1);
            Item sink = null;
            
            double[] per_op = new double[2];
            for (int kind = 0; kind < 2; kind++) {
                int64 start = get_monotonic_time();
                for (int ctr = 0; ctr < ops; ctr++) {
                    int index = indexes[ctr];
                    Item item = new Item(0);
                    switch (which) {
                        case 0:
                            sink = (kind == 0) ? gee.get(index) : tiered.get(index);
                            break;
                        case 1:
                            if (kind == 0) gee.insert(index, item); else tiered.insert(index, item);
                            break;
                        case 2:
                            if (kind == 0) gee.insert(0, item); else tiered.insert(0, item);
                            break;
                        case 3:
                            if (kind == 0) gee.add(item); else tiered.add(item);
                            break;
                        case 4:
                            sink = (kind == 0) ? gee.remove_at(index % gee.size) : tiered.remove_at(index % tiered.size);
                            break;
                        default:
                            sink = (kind == 0) ? gee.remove_at(0) : tiered.remove_at(0);
                            break;
                    }
                }
                per_op[kind] = (get_monotonic_time() - start) / (double) ops;
                // put the list back to its size for the next operation
                if (which == 1 || which == 2 || which == 3) {
                    for (int ctr = 0; ctr < ops; ctr++) {
                        if (kind == 0) gee.remove_at(gee.size - 1); else tiered.remove_at(tiered.size - 1);
                    }
                } else if (which == 4 || which == 5) {
                    for (int ctr = 0; ctr < ops; ctr++) {
                        if (kind == 0) gee.add(new Item(0)); else tiered.add(new Item(0));
                    }
                }
            }
            
            print("%10d %-14s %12.3f %12.3f\n", n, names[which], per_op[0], per_op[1]);
            sink = null;
        }
    }
}

int[] sorted_random(Rand rand, int count, int upper) {
    int[] values = new int[count];
    for (int ctr = 0; ctr < count; ctr++)
        values[ctr] = rand.int_range(0, upper);
    // a heap sort would do; this is a bench, the arrays are small
    GLib.qsort_with_data<int>(values, sizeof(int), (a, b) => a - b);
    
    return values;
}

// Batches: Gee goes through the list once for each item (from the back), the tiered list in one
// go; microseconds per batch
void bench_batch() {
    Rand rand = new Rand.with_seed(11);
    print("\n%10s %-26s %12s %12s\n", "items", "batch", "Gee us", "Tiered us");
    foreach (int n in new int[] { 100000, 1000000 }) {
        foreach (int total in new int[] { 75, 1000, 10000, n / 4 }) {
            // scattered
            double[] insert_scattered = new double[2];
            double[] remove_scattered = new double[2];
            for (int kind = 0; kind < 2; kind++) {
                Gee.ArrayList<Item> gee = new Gee.ArrayList<Item>();
                TieredList<Item> tiered = new TieredList<Item>();
                for (int ctr = 0; ctr < n; ctr++) {
                    Item item = new Item(ctr);
                    gee.add(item);
                    tiered.add(item);
                }
                int[] positions = sorted_random(rand, total, n + 1);
                Gee.ArrayList<Item> added = new Gee.ArrayList<Item>();
                for (int ctr = 0; ctr < total; ctr++)
                    added.add(new Item(0));
                
                int64 start = get_monotonic_time();
                if (kind == 0) {
                    for (int ctr = total - 1; ctr >= 0; ctr--)
                        gee.insert(positions[ctr], added[ctr]);
                } else {
                    tiered.insert_many(positions, added);
                }
                insert_scattered[kind] = get_monotonic_time() - start;
                
                int[] indexes = sorted_random(rand, total * 2, gee.size);
                // unique
                int[] unique = new int[indexes.length];
                int unique_count = 0;
                foreach (int index in indexes) {
                    if (unique_count == 0 || unique[unique_count - 1] != index)
                        unique[unique_count++] = index;
                }
                unique = unique[0 : unique_count];
                start = get_monotonic_time();
                if (kind == 0) {
                    for (int ctr = unique.length - 1; ctr >= 0; ctr--)
                        gee.remove_at(unique[ctr]);
                } else {
                    tiered.remove_indexes(unique);
                }
                remove_scattered[kind] = get_monotonic_time() - start;
            }
            print("%10d %-26s %12.0f %12.0f\n", n, "insert %d scattered".printf(total),
                insert_scattered[0], insert_scattered[1]);
            print("%10d %-26s %12.0f %12.0f\n", n, "remove ~%d scattered".printf(total * 2),
                remove_scattered[0], remove_scattered[1]);
        }
        
        // a run in the middle
        foreach (int total in new int[] { 100, 10000 }) {
            Gee.ArrayList<Item> gee = new Gee.ArrayList<Item>();
            TieredList<Item> tiered = new TieredList<Item>();
            for (int ctr = 0; ctr < n; ctr++) {
                Item item = new Item(ctr);
                gee.add(item);
                tiered.add(item);
            }
            Gee.ArrayList<Item> added = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < total; ctr++)
                added.add(new Item(0));
            int64 start = get_monotonic_time();
            gee.insert_all(n / 2, added);
            double gee_insert = get_monotonic_time() - start;
            start = get_monotonic_time();
            tiered.insert_all_at(n / 2, added);
            double tiered_insert = get_monotonic_time() - start;
            start = get_monotonic_time();
            for (int ctr = 0; ctr < total; ctr++)
                gee.remove_at(n / 2);
            double gee_remove = get_monotonic_time() - start;
            start = get_monotonic_time();
            tiered.remove_range(n / 2, total);
            double tiered_remove = get_monotonic_time() - start;
            print("%10d %-26s %12.0f %12.0f\n", n, "insert run of %d".printf(total), gee_insert, tiered_insert);
            print("%10d %-26s %12.0f %12.0f\n", n, "remove run of %d".printf(total), gee_remove, tiered_remove);
        }
    }
}

// remove_all of 73% of the items, scattered through the list in its order: what hiding the photos
// that a filter does not let through asks of the list.  Gee.ArrayList, which mainline's SortedList
// uses, against TieredList; Gee is not run above 300,000 items, where it takes minutes
const int GEE_LIMIT = 300000;

void bench_remove_all() {
    print("\n%10s %10s %12s %12s\n", "items", "removed", "Gee ms", "Tiered ms");
    // TIERED_LIST_BENCH_SIZES="200000,1000000" chooses the sizes; Gee is run only up to 300,000 items
    int[] sizes = { 100000, 200000, 300000, 1000000 };
    string? chosen = Environment.get_variable("TIERED_LIST_BENCH_SIZES");
    if (chosen != null) {
        sizes = {};
        foreach (string size in chosen.split(","))
            sizes += int.parse(size);
    }
    foreach (int n in sizes) {
        Gee.ArrayList<Item> gee = new Gee.ArrayList<Item>();
        TieredList<Item> tiered = new TieredList<Item>();
        Gee.ArrayList<Item> doomed = new Gee.ArrayList<Item>();
        for (int ctr = 0; ctr < n; ctr++) {
            Item item = new Item(ctr);
            tiered.add(item);
            if (n <= GEE_LIMIT)
                gee.add(item);
            if (((uint64) ctr * 2654435761UL) % 100 >= 27)
                doomed.add(item);
        }
        
        string gee_ms = "-";
        if (n <= GEE_LIMIT) {
            int64 start = get_monotonic_time();
            gee.remove_all(doomed);
            gee_ms = "%.1f".printf((get_monotonic_time() - start) / 1000.0);
            assert(gee.size == n - doomed.size);
        }
        
        int64 start = get_monotonic_time();
        tiered.remove_all(doomed);
        double tiered_ms = (get_monotonic_time() - start) / 1000.0;
        assert(tiered.size == n - doomed.size);
        print("%10d %10d %12s %12.1f\n", n, doomed.size, gee_ms, tiered_ms);
    }
    
    // few entries at random places, where the choice of one pass or a search for each matters; the
    // loop of remove() is what remove_all() did for every number of entries
    print("\nfew entries, 1,000,000 items\n%10s %14s %14s\n", "removed", "loop ms", "remove_all ms");
    foreach (int total in new int[] { 1, 4, 16, 31, 32, 64, 256, 1024 }) {
        double[] ms = new double[2];
        for (int kind = 0; kind < 2; kind++) {
            TieredList<Item> tiered = new TieredList<Item>();
            Gee.ArrayList<Item> all = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < 1000000; ctr++) {
                Item item = new Item(ctr);
                tiered.add(item);
                all.add(item);
            }
            Rand rand = new Rand.with_seed(total);
            Gee.ArrayList<Item> entries = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < total; ctr++)
                entries.add(all[rand.int_range(0, 1000000)]);
            
            int64 start = get_monotonic_time();
            if (kind == 0) {
                foreach (Item entry in entries)
                    tiered.remove(entry);
            } else {
                tiered.remove_all(entries);
            }
            ms[kind] = (get_monotonic_time() - start) / 1000.0;
        }
        print("%10d %14.2f %14.2f\n", total, ms[0], ms[1]);
    }
}

// The width the tree starts with: the cost of a random insert and of get
void bench_width() {
    Rand rand = new Rand.with_seed(13);
    print("\n%10s %6s %12s %12s %12s\n", "items", "width", "insert us", "remove us", "get us");
    foreach (int n in new int[] { 1000, 10000, 100000, 1000000 }) {
        for (int bits = 3; bits <= 7; bits++) {
            if ((1 << (bits * 3)) < n)
                continue;
            TieredList<Item> list = new TieredList<Item>.with_width_bits(bits);
            for (int ctr = 0; ctr < n; ctr++)
                list.add(new Item(ctr));
            int ops = 20000;
            int64 start = get_monotonic_time();
            for (int ctr = 0; ctr < ops; ctr++)
                list.insert(rand.int_range(0, n), new Item(0));
            double insert = (get_monotonic_time() - start) / (double) ops;
            start = get_monotonic_time();
            for (int ctr = 0; ctr < ops; ctr++)
                list.remove_at(rand.int_range(0, n));
            double remove = (get_monotonic_time() - start) / (double) ops;
            Item sink = null;
            start = get_monotonic_time();
            for (int ctr = 0; ctr < ops * 10; ctr++)
                sink = list.get(rand.int_range(0, n));
            double get = (get_monotonic_time() - start) / (double) (ops * 10);
            print("%10d %6d %12.3f %12.3f %12.3f\n", n, 1 << bits, insert, remove, get);
        }
    }
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/tiered-list/mixed", test_mixed);
    Test.add_func("/tiered-list/fill-and-empty", test_fill_and_empty);
    Test.add_func("/tiered-list/nulls-and-clear", test_nulls_and_clear);
    Test.add_func("/tiered-list/reference-counts", test_reference_counts);
    Test.add_func("/tiered-list/gee-interface", test_gee_interface);
    Test.add_func("/tiered-list/list-iterator", test_list_iterator);
    Test.add_func("/tiered-list/foreach-offsets", test_foreach_offsets);
    Test.add_func("/tiered-list/other-types", test_other_types);
    Test.add_func("/tiered-list/runs", test_runs);
    Test.add_func("/tiered-list/scattered", test_scattered);
    Test.add_func("/tiered-list/batch-reference-counts", test_batch_reference_counts);
    Test.add_func("/tiered-list/layouts", test_layouts);
    Test.add_func("/tiered-list/add-all", test_add_all);
    Test.add_func("/tiered-list/remove-all", test_remove_all);
    Test.add_func("/tiered-list/upper-bound", test_upper_bound);
    Test.add_func("/tiered-list/insert-sorted", test_insert_sorted);
    if (Environment.get_variable("TIERED_LIST_BENCH") != null) {
        Test.add_func("/tiered-list/bench", bench);
        Test.add_func("/tiered-list/bench-batch", bench_batch);
        Test.add_func("/tiered-list/bench-width", bench_width);
        Test.add_func("/tiered-list/bench-remove-all", bench_remove_all);
    }
    Test.run();
}
