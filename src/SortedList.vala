/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

public delegate int64 Comparator(void *a, void *b);

// The number a Comparator orders by first: for items a and b, if the key of a is less than the key
// of b, the Comparator must say that a comes first (in the ascending direction).
public delegate int64 SortKey(void *item);

public class SortedList<G> : Object, Gee.Traversable<G>, Gee.Iterable<G>, Gee.Collection<G> {
    // A plain array while the list is small, where inserting is a memory move that costs next to
    // nothing; a tiered list above TIERED_THRESHOLD items, where an array makes every batch cost in
    // proportion to the size of the list.
    private Gee.List<G> list;
    private TieredList<G>? tiered = null;
    private const int TIERED_THRESHOLD = 32768;
    private unowned Comparator? cmp;
    
    public SortedList(Comparator? cmp = null) {
        this.list = new Gee.ArrayList<G>();
        this.cmp = cmp;
    }
    
    public Type element_type {
        get { return typeof(G); } 
    }
    
    public bool read_only {
        get { return list.read_only; }
    }
    
    public Gee.Iterator<G?> iterator() {
        return list.iterator();
    }
    
    public bool foreach(Gee.ForallFunc<G> f) {
        return list.foreach(f);
    }
    
    public bool add(G? item) {
        if (cmp == null)
            list.add(item);
        else
            list.insert(get_sorted_insert_pos(item), item);
        
#if VERIFY_SORTED_LIST
        assert(is_sorted());
#endif
        
        return true;
    }
    
    public bool add_all(Gee.Collection<G> collection) {
        if (collection.size == 0)
            return false;
        
        Gee.List<G> as_list = collection as Gee.List<G>;
        if (as_list != null)
            return add_list(as_list);
        
        if (cmp == null)
            return list.add_all(collection);
        
        bool changed = false;
        if (collection.size == 1) {
            Gee.Iterator<G> iter = collection.iterator();
            iter.next();
            G item = iter.get();
            
            list.insert(get_sorted_insert_pos(item), item);
            changed = true;
        } else {
            Gee.List<G> items = new Gee.ArrayList<G>();
            items.add_all(collection);
            
            changed = add_sorted_batch(items);
        }
        
#if VERIFY_SORTED_LIST
        assert(is_sorted());
#endif
        return changed;
    }
    
    public bool add_list(Gee.List<G> items) {
        bool added = false;
        if (items.size == 0) {
            // do nothing, return false
        } else if (cmp != null) {
            // don't use a batch insert if the number of items is one ... a binary
            // insertion sort with the insert is quicker
            if (items.size == 1) {
                list.insert(get_sorted_insert_pos(items.get(0)), items.get(0));
                added = true;
            } else {
                added = add_sorted_batch(items);
            }
        } else {
            added = list.add_all(items);
        }
        
#if VERIFY_SORTED_LIST
        assert(is_sorted());
#endif
        
        return added;
    }
    
    public void clear() {
        list.clear();
    }
    
    public bool contains(G? item) {
        return list.contains(item);
    }
    
    public bool contains_all(Gee.Collection<G> collection) {
        return list.contains_all(collection);
    }
    
    public bool is_empty {
        get {
            return list.is_empty;
        }
    }
    
    public bool remove(G? item) {
        return list.remove(item);
    }
    
    public bool remove_all(Gee.Collection<G> collection) {
        return list.remove_all(collection);
    }
    
    public bool retain_all(Gee.Collection<G> collection) {
        return list.retain_all(collection);
    }
    
    public int size {
        get { return list.size; }
    }
    
    public inline int get_count() {
        return list.size;
    }
    
    public G? get_at(int index) {
        return list.get(index);
    }
    
    private int binary_search(G search, EqualFunc<G>? equal_func) {
        assert(cmp != null);
        
        int min = 0;
        int max = list.size;
        for (;;) {
            int mid = min + ((max - min) / 2);
            G item = list.get(mid);
            
            if (equal_func != null && equal_func(item, search))
                return mid;
            
            int64 compare = cmp(item, search);
            if (compare == 0)
                return mid;
            else if (compare > 0)
                max =  mid - 1;
            else
                min = mid + 1;
            
            if (min > max)
                break;
        }
        
        return -1;
    }
    
    // index_of uses the Comparator to find the item being searched for.  Because SortedList allows
    // for items identified as equal by the Comparator to co-exist in the list, this method will
    // return the first item found where its compare() method returns zero.  Use locate() if a
    // specific EqualFunc is required for searching.
    //
    // Also, index_of() cannot be reliably used to find an item if it has been altered in such a
    // way that it is no longer sorted properly.  Use locate() for that.
    public int index_of(G search) {
        return cmp != null ? binary_search(search, null) : locate(search, false);
    }
    
    // See notes at index_of for the difference between this method and it.
    public int locate(G search, bool altered, EqualFunc<G> equal_func = direct_equal) {
        if (cmp == null || altered) {
            int count = list.size;
            for (int ctr = 0; ctr < count; ctr++) {
                if (equal_func(list.get(ctr), search))
                    return ctr;
            }
            
            return -1;
        }
        
        return binary_search(search, equal_func);
    }
    
    public Gee.Collection<G> read_only_view {
        owned get {
            return list.read_only_view;
        }
    }
    
    public Gee.List<G> read_only_view_as_list {
        owned get {
            return list.read_only_view;
        }
    }
    
    public G? remove_at(int index) {
        return list.remove_at(index);
    }
    
    public G[] to_array() {
        return list.to_array();
    }
    
    // Reverses the order of the items. A list sorted by a comparator whose result is negated for
    // the opposite direction is then sorted by that comparator, without comparing anything.
    public void reverse() {
        for (int low = 0, high = list.size - 1; low < high; low++, high--) {
            G low_item = list.get(low);
            list.set(low, list.get(high));
            list.set(high, low_item);
        }
        
#if VERIFY_SORTED_LIST
        assert(is_sorted());
#endif
    }
    
    public void resort(Comparator new_cmp) {
        cmp = new_cmp;
        
        merge_sort();
        
#if VERIFY_SORTED_LIST
        assert(is_sorted());
#endif
    }
    
    // Sorts the items by their keys, a pass of a radix sort for every 16 bits of the range of the
    // keys, and then by the Comparator the items that have the same key. The result is the one
    // resort() gives, for the cost of reading each key once instead of the comparisons of a merge
    // sort. descending is for a Comparator that reverses its whole result, ties included.
    public void resort_by_key(Comparator new_cmp, SortKey key, bool descending) {
        cmp = new_cmp;
        
        int count = list.size;
        if (count > 0) {
            void*[] items = new void*[count];
            int64[] keys = new int64[count];
            int64 min = int64.MAX;
            int64 max = int64.MIN;
            for (int ctr = 0; ctr < count; ctr++) {
                G item = list.get(ctr);
                items[ctr] = (void *) item;
                keys[ctr] = key(items[ctr]);
                min = int64.min(min, keys[ctr]);
                max = int64.max(max, keys[ctr]);
            }
            
            // each pass is stable, so the items that have the same key stay in the order they have
            uint64 range = (uint64) max - (uint64) min;
            void*[] moved_items = new void*[count];
            int64[] moved_keys = new int64[count];
            for (int shift = 0; shift < 64 && (range >> shift) != 0; shift += 16) {
                int[] offsets = new int[65537];
                for (int ctr = 0; ctr < count; ctr++)
                    offsets[(int) ((((uint64) keys[ctr] - (uint64) min) >> shift) & 0xffff) + 1]++;
                for (int digit = 0; digit < 65536; digit++)
                    offsets[digit + 1] += offsets[digit];
                
                for (int ctr = 0; ctr < count; ctr++) {
                    int digit = (int) ((((uint64) keys[ctr] - (uint64) min) >> shift) & 0xffff);
                    int position = offsets[digit]++;
                    moved_items[position] = items[ctr];
                    moved_keys[position] = keys[ctr];
                }
                
                void*[] swap_items = items;
                items = moved_items;
                moved_items = swap_items;
                int64[] swap_keys = keys;
                keys = moved_keys;
                moved_keys = swap_keys;
            }
            
            if (descending) {
                for (int low = 0, high = count - 1; low < high; low++, high--) {
                    void *item = items[low];
                    items[low] = items[high];
                    items[high] = item;
                    int64 item_key = keys[low];
                    keys[low] = keys[high];
                    keys[high] = item_key;
                }
            }
            
            // the items that have the same key are ordered by the Comparator
            int start = 0;
            while (start < count) {
                int end = start + 1;
                while (end < count && keys[end] == keys[start])
                    end++;
                
                if (end - start > 1)
                    _merge_sort(items, moved_items, start, end - 1);
                
                start = end;
            }
            
            for (int ctr = 0; ctr < count; ctr++) {
                unowned G item = (G) items[ctr];
                list.set(ctr, item);
            }
        }
        
#if VERIFY_SORTED_LIST
        assert(is_sorted());
#endif
    }
    
    // Returns true if item has moved.
    public bool resort_item(G item) {
        int index = locate(item, true);
        assert(index >= 0);
        
        int new_index = get_sorted_insert_pos(item);
        
        if (index == new_index)
            return false;
        
        // insert in such a way to avoid index shift (performing the rightmost
        // operation before the leftmost)
        if (new_index > index) {
            list.insert(new_index, item);
            G removed_item = list.remove_at(index);
            assert(item == removed_item);
        } else {
            G removed_item = list.remove_at(index);
            assert(item == removed_item);
            list.insert(new_index, item);
        }
        
#if VERIFY_SORTED_LIST
        assert(is_sorted());
#endif
        
        return true;
    }
    
    private int get_sorted_insert_pos(G? item) {
        int low = 0;
        int high = list.size;
        for (;;) {
            if (low == high)
                return low;
            
            int mid = low + ((high - low) / 2);
            
            // watch for the situation where the item is already in the list (can happen with
            // resort_item())
            G cmp_item = list.get(mid);
            if (item == cmp_item) {
                // if at the end of the list, add it there
                if (mid >= list.size - 1)
                    return list.size;
                
                cmp_item = list.get(mid + 1);
            }
            
            int64 result = cmp(item, cmp_item);
            if (result < 0)
                high = mid;
            else if (result > 0)
                low = mid + 1;
            else
                return mid;
        }
    }

    public SortedList<G> copy() {
        SortedList<G> copy = new SortedList<G>(cmp);

        copy.list.add_all(list);

        return copy;
    }
    
#if VERIFY_SORTED_LIST
    private bool is_sorted() {
        if (cmp == null)
            return true;
        
        int length = list.size;
        for (int ctr = 1; ctr < length; ctr++) {
            if (cmp(list.get(ctr - 1), list.get(ctr)) >= 0) {
                critical("Out of order: %d and %d", ctr - 1, ctr);
                
                return false;
            }
        }
        
        return true;
    }
#endif
    
    // Inserting an item into the list moves every item after it with one memory move, which costs
    // about this many times less per item than what the list does to take a reference on an item
    // when it is rewritten (measured with Gee 0.20, arm64: 0.15 ns against 30 ns).
    private const int64 REWRITE_COST_PER_MOVE = 128;
    
    // With this many times more new items than items in the list, merge sort both.  Measured with
    // 100 to 1,000 items in the list: searching is not slower below 5 times, and 3% to 10% slower
    // above 10 times.
    private const int MERGE_SORT_RATIO = 8;
    
    // Adds two or more items to the list, which is already sorted.  The cost depends on the new
    // items and where they land, not on the size of the list: sorting the list again costs at
    // least a comparison for every item in it, and a merge sort that really merges also takes a
    // reference on every item it moves, for each batch.
    //
    // 1. The new items are sorted by themselves.
    // 2. If all of them go after the last item of the list, they are appended.
    // 3. Otherwise the insertion point of each is found, starting where the previous one ended
    //    and growing the step (a "galloping" search), so that items that land close to each
    //    other are cheap to place.  Items that compare equal to items of the list go after them,
    //    as with a stable sort of the list followed by the new items.
    // 4. For a few items, each is inserted, from the end of the list to the front so that the
    //    insertion points that are left stay right.  For many, the list is rewritten once from
    //    the first insertion point, with the items merged in.  Which one is cheaper is worked out
    //    from the number of items each moves.
    //
    // The list has to be sorted by the current comparator.  Use resort() when it might not be.
    private bool add_sorted_batch(Gee.List<G> items) {
        assert(cmp != null);
        
        int add_count = items.size;
        if (add_count == 0)
            return false;
        
        // The list is not what costs when there are many more new items than items in the list,
        // and then looking for where each goes takes more comparisons than merge sorting both.
        int list_count = list.size;
        if (list_count > 0 && add_count / MERGE_SORT_RATIO > list_count)
            return merge_sort(items);
        
        void*[] raw = new void*[add_count];
        for (int ctr = 0; ctr < add_count; ctr++) {
            G item = items.get(ctr);
            raw[ctr] = (void *) item;
        }
        
        if (add_count > 1)
            _merge_sort(raw, new void*[add_count], 0, add_count - 1);
        
        G[] batch = new G[add_count];
        for (int ctr = 0; ctr < add_count; ctr++) {
            unowned G item = (G) raw[ctr];
            batch[ctr] = item;
        }
        
        if (list_count == 0 || compare_to_item(list_count - 1, batch[0]) <= 0) {
            for (int ctr = 0; ctr < add_count; ctr++)
                list.add(batch[ctr]);
            
            return true;
        }
        
        // positions[i] is the index in the list the item batch[i] is inserted before
        int[] positions = new int[add_count];
        int low = 0;
        for (int ctr = 0; ctr < add_count; ctr++) {
            int pos = (ctr == 0)
                ? upper_bound(batch[ctr], low, list_count)
                : gallop_upper_bound(batch[ctr], low, list_count);
            
            positions[ctr] = pos;
            low = pos;
        }
        
        if (tiered == null && list_count + add_count > TIERED_THRESHOLD)
            switch_to_tiered();
        
        if (tiered != null) {
            Gee.ArrayList<G> sorted_items = new Gee.ArrayList<G>();
            for (int ctr = 0; ctr < add_count; ctr++)
                sorted_items.add(batch[ctr]);
            
            tiered.insert_many(positions, sorted_items);
            
            return true;
        }
        
        // inserting from the back, an item moves what is after it in the list and the items
        // that were inserted before it
        int64 insert_moves = 0;
        for (int ctr = 0; ctr < add_count; ctr++)
            insert_moves += (list_count - positions[ctr]) + (add_count - 1 - ctr);
        
        // everything before the first insertion point stays where it is
        int first = positions[0];
        int merged_count = (list_count - first) + add_count;
        
        if (insert_moves <= (int64) merged_count * REWRITE_COST_PER_MOVE) {
            for (int ctr = add_count - 1; ctr >= 0; ctr--)
                list.insert(positions[ctr], batch[ctr]);
        } else {
            G[] merged = new G[merged_count];
            
            int out_index = 0;
            int from = first;
            for (int ctr = 0; ctr < add_count; ctr++) {
                while (from < positions[ctr])
                    merged[out_index++] = item_at(from++);
                
                merged[out_index++] = batch[ctr];
            }
            
            while (from < list_count)
                merged[out_index++] = item_at(from++);
            
            assert(out_index == merged_count);
            
            for (int ctr = 0; ctr < merged_count; ctr++) {
                if (first + ctr < list_count)
                    list.set(first + ctr, merged[ctr]);
                else
                    list.add(merged[ctr]);
            }
        }
        
        return true;
    }
    
    private void switch_to_tiered() {
        TieredList<G> store = new TieredList<G>();
        foreach (G item in list)
            store.add(item);
        
        tiered = store;
        list = store;
    }
    
    // list.get() hands out a reference. Passed straight into the comparator, which takes a plain pointer, or into an
    // array, it is not given back, so these two hold it in a local that is.
    private int64 compare_to_item(int index, G item) {
        G at = list.get(index);
        
        return cmp(at, item);
    }
    
    private G item_at(int index) {
        G at = list.get(index);
        
        return at;
    }
    
    // The index of the first item in [low, high) that is greater than item, or high.
    private int upper_bound(G item, int low, int high) {
        while (low < high) {
            int mid = low + ((high - low) / 2);
            if (compare_to_item(mid, item) > 0)
                high = mid;
            else
                low = mid + 1;
        }
        
        return low;
    }
    
    // The same as upper_bound(item, low, high), for an item that is probably close to low: the
    // cost is the logarithm of the distance.
    private int gallop_upper_bound(G item, int low, int high) {
        if (low >= high || compare_to_item(low, item) > 0)
            return low;
        
        // list[known_le] <= item.  Move it forward in steps that double until one is greater
        // than item or the end of the range is reached.
        int known_le = low;
        int step = 1;
        int probe = low + step;
        while (probe < high && compare_to_item(probe, item) <= 0) {
            known_le = probe;
            step <<= 1;
            probe = low + step;
        }
        
        if (probe > high)
            probe = high;
        
        return upper_bound(item, known_le + 1, probe);
    }
    
    // The items are sorted as plain pointers. An array of G takes and drops a reference each time
    // an item is copied, several times for every step of a merge, and that was most of the time of
    // a sort that has to merge. The list (and the items being added, which the caller holds)
    // keep every item alive while it is sorted, and each reference is changed once, when the sorted
    // items are put back.
    private bool merge_sort(Gee.List<G>? add = null) {
        assert(cmp != null);
        
        int list_count = list.size;
        int add_count = (add != null) ? add.size : 0;
        
        int count = list_count + add_count;
        if (count == 0)
            return false;
        
        void*[] array = new void*[count];
        int offset = 0;
        
        while (offset < list_count) {
            G item = list.get(offset);
            array[offset] = (void *) item;
            offset++;
        }
        
        if (add != null) {
            int add_ctr = 0;
            while (offset < count) {
                G item = add.get(add_ctr++);
                array[offset] = (void *) item;
                offset++;
            }
        }
        
        assert(offset == count);
        
        _merge_sort(array, new void*[count], 0, count - 1);
        
        offset = 0;
        while (offset < list_count) {
            unowned G item = (G) array[offset];
            list.set(offset, item);
            offset++;
        }
        
        while (offset < count) {
            unowned G item = (G) array[offset];
            list.insert(offset, item);
            offset++;
        }
        
        return true;
    }
    
    private void _merge_sort(void*[] array, void*[] scratch, int start_index, int end_index) {
        assert(start_index <= end_index);
        
        int count = end_index - start_index + 1;
        if (count <= 1)
            return;
        
        int middle_index = start_index + (count / 2);
        
        _merge_sort(array, scratch, start_index, middle_index - 1);
        _merge_sort(array, scratch, middle_index, end_index);
        
        if (cmp(array[middle_index - 1], array[middle_index]) > 0)
            merge(array, scratch, start_index, middle_index, end_index);
    }
    
    private void merge(void*[] array, void*[] scratch, int start_index, int middle_index, int end_index) {
        assert(start_index < end_index);
        
        int count = end_index - start_index + 1;
        int left_start = start_index;
        int left_end = middle_index - 1;
        int right_start = middle_index;
        int right_end = end_index;
        
        assert(scratch.length >= count);
        int scratch_index = 0;
        
        while (left_start <= left_end && right_start <= right_end) {
            void *left = array[left_start];
            void *right = array[right_start];
            
            if (cmp(left, right) <= 0) {
                scratch[scratch_index++] = left;
                left_start++;
            } else {
                scratch[scratch_index++] = right;
                right_start++;
            }
        }
        
        while (left_start <= left_end)
            scratch[scratch_index++] = array[left_start++];
        
        while (right_start <= right_end)
            scratch[scratch_index++] = array[right_start++];
        
        assert(scratch_index == count);
        
        scratch_index = 0;
        for (int list_index = start_index; list_index <= end_index; list_index++)
            array[list_index] = scratch[scratch_index++];
    }
}
