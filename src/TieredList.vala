/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A list with O(1) access by index (three pointer hops) whose insert and remove cost about the
// same wherever they happen, instead of moving every item after the place.
//
// It is a tiered vector, as engineered in Bille, Christiansen, Ettienne and Goertz, "Fast Dynamic
// Arrays" (ESA 2017, arXiv:1711.00275).  The list is a tree in which every leaf holds
// 2^leaf_bits items and every node above the leaves has 2^node_bits children; the root is at
// height top (0: the root is the only leaf, and the list is one circular array).  A leaf is not an
// object of its own: the leaves under a node of height 1 are the runs of 2^leaf_bits slots of that
// node's items, one after the other, and their offsets are in the node (so that reading an item
// costs what it costs in an array once the node above the leaves is in the cache).  A node holds
// the items of its subtree as a circular array: its logical position i is slot (i + offset) mod
// capacity of the concatenation of the logical positions of its children.  Moving a range of
// items one place to the right then costs, in each node, moving the items at the ends of the
// range and adding 1 to the offset of each child that the range covers completely.
//
// The tree is built when it is needed and grows by rebuilding with a larger layout when it is
// full, so the cost of that is spread over the inserts that fill it: one leaf while the list
// holds up to 2^FLAT_BITS items, then a tree of two levels up to 2^SHORT_BITS, then of TIERS.  Nodes that have been emptied are
// not freed until the list is cleared.
//
// The items are whatever Gee.ArrayList would hold for G: a reference for an object, a copy for a
// string, the value itself for an int.  The list never looks inside one, it takes a copy when an
// item goes in, moves the pointer while it is in the list, and drops it when it comes out.
//
// The items are owned references.  They are moved between slots as raw pointers, without taking
// and dropping a reference, so every slot holds either nothing or exactly one reference.
// How a search of a sorted TieredList compares two items, as plain pointers: less than 0, 0 or more
// than 0 as the first is before, the same as or after the second
public delegate int64 TieredListCompare(void *a, void *b);

public class TieredList<G> : Gee.AbstractList<G> {
    // The levels of the tree, the leaves included
    private const int TIERS = 3;
    // Up to 2^FLAT_BITS items the list is one leaf (0: it is a tree from the start)
    private const int FLAT_BITS = 16;
    // Up to 2^SHORT_BITS items the tree has two levels, and TIERS above (0: always TIERS)
    private const int SHORT_BITS = 20;
    // The leaves of the tree hold 2^LEAF_BITS items and the nodes grow (0: leaves and nodes are as
    // wide and grow together)
    private const int LEAF_BITS = 0;
    // The width the list starts with
    private const int START_BITS = 4;
    // 2^30 items: the capacity is a shift of 1
    private const int MAX_BITS = 30;

    private class Node<G> {
        // Position 0 of the node is in this slot of its circular array
        public int offset = 0;
        // Nodes of height 2 and more
        public Node<G>[]? children = null;
        // A node of height 1: its leaves, one after the other, and the offset of each.  The root of
        // a list that is one leaf: that leaf, and its offset.
        public G[]? items = null;
        public int[]? leaf_offsets = null;
    }

    // the layouts this list takes
    private int flat_bits;
    private int short_bits;
    private int fixed_leaf_bits;
    private int start_bits;
    // the layout it has
    private int top;
    private int leaf_bits;
    private int node_bits;
    private Node<G> root;
    private int count = 0;
    // changes whenever items move, so that an iterator knows when the leaf it is in is no longer
    // where its position is
    private int stamp = 0;
    private Gee.EqualDataFunc<G> equal_func;
    // false when the list was made with an equal function of its own, which no hash function goes with
    private bool default_equal = false;
    
    public TieredList(owned Gee.EqualDataFunc<G>? equal_func = null) {
        this.with_layout(FLAT_BITS, SHORT_BITS, LEAF_BITS, START_BITS, (owned) equal_func);
    }
    
    // A tree from the start whose leaves and nodes are 2^width_bits wide and grow together.  A
    // small width is for tests
    public TieredList.with_width_bits(int width_bits, owned Gee.EqualDataFunc<G>? equal_func = null) {
        this.with_layout(0, 0, 0, width_bits, (owned) equal_func);
    }
    
    // One leaf up to 2^flat_bits items (0: never), then a tree of two levels up to 2^short_bits items
    // (0: never) and of TIERS above, whose leaves hold 2^leaf_bits items (0: as wide as the nodes,
    // growing with them), starting at 2^start_bits.  For tests and measurements
    public TieredList.with_layout(int flat_bits, int short_bits, int leaf_bits, int start_bits,
        owned Gee.EqualDataFunc<G>? equal_func = null) {
        assert(start_bits >= 1 && start_bits * TIERS <= MAX_BITS);
        assert(flat_bits >= 0 && flat_bits <= MAX_BITS);
        assert(leaf_bits >= 0 && leaf_bits + TIERS - 1 <= MAX_BITS);
        this.flat_bits = flat_bits;
        this.short_bits = short_bits;
        this.fixed_leaf_bits = leaf_bits;
        this.start_bits = start_bits;
        set_layout_for(1);
        this.root = new Node<G>();
        this.equal_func = (owned) equal_func;
        if (this.equal_func == null) {
            this.equal_func = Gee.Functions.get_equal_func_for(typeof(G));
            default_equal = true;
        }
    }
    
    // The smallest layout of this list that holds needed items
    private void set_layout_for(int needed) {
        int bits = start_bits;
        while (bits < MAX_BITS && (1 << bits) < needed)
            bits++;
        
        int tiers = (TIERS > 2 && bits <= short_bits) ? 2 : TIERS;
        if (tiers == 1 || bits <= flat_bits) {
            top = 0;
            leaf_bits = bits;
            node_bits = 0;
        } else if (fixed_leaf_bits == 0) {
            int width = start_bits;
            while (width * tiers < bits)
                width++;
            top = tiers - 1;
            leaf_bits = width;
            node_bits = width;
        } else {
            top = tiers - 1;
            leaf_bits = fixed_leaf_bits;
            node_bits = 1;
            while (leaf_bits + top * node_bits < bits)
                node_bits++;
        }
        // not more than the widest tree holds
        assert(leaf_bits + top * node_bits <= MAX_BITS && (1 << (leaf_bits + top * node_bits)) >= needed);
    }
    
    public override int size {
        get { return count; }
    }
    
    public override bool read_only {
        get { return false; }
    }
    
    private inline int capacity {
        get { return 1 << (leaf_bits + top * node_bits); }
    }
    
    // log2 of the items a child of a node at this height (1 or more) holds
    private inline int child_bits(int height) {
        return leaf_bits + (height - 1) * node_bits;
    }

    private inline void **raw(G[] array) {
        return (void **) &array[0];
    }

    // An item as an owned pointer: the reference (or copy) that a slot holds
    private void *acquire(G? item) {
        G copy = item;

        return (void *) (owned) copy;
    }

    // An owned pointer back as an item, whose reference goes to the caller
    private G release(void *pointer) {
        return (G) (owned) pointer;
    }

    // Moves length slots of a leaf of size slots from logical position from to logical position
    // to (the two may overlap), with a memory move for each part that does not wrap around
    private static void move_slots(void **slots, int size, int offset, int from, int to, int length) {
        if (length <= 0 || from == to)
            return;
        
        int mask = size - 1;
        if (to < from) {
            int done = 0;
            while (done < length) {
                int source = (from + done + offset) & mask;
                int target = (to + done + offset) & mask;
                int run = int.min(length - done, int.min(size - source, size - target));
                Memory.move(&slots[target], &slots[source], (size_t) run * sizeof(void *));
                done += run;
            }
        } else {
            // from the end, so that what is moved is not overwritten first
            int left = length;
            while (left > 0) {
                int source_end = ((from + left - 1 + offset) & mask) + 1;
                int target_end = ((to + left - 1 + offset) & mask) + 1;
                int run = int.min(left, int.min(source_end, target_end));
                Memory.move(&slots[target_end - run], &slots[source_end - run],
                    (size_t) run * sizeof(void *));
                left -= run;
            }
        }
    }
    
    // Copies length slots of a leaf from logical position from to an array, and empties them if
    // asked to; or the other way, from the array into the leaf
    private static void copy_out(void **slots, int size, int offset, int from, void **to, int length,
        bool empty) {
        int mask = size - 1;
        int done = 0;
        while (done < length) {
            int source = (from + done + offset) & mask;
            int run = int.min(length - done, size - source);
            Memory.copy(&to[done], &slots[source], (size_t) run * sizeof(void *));
            if (empty)
                Memory.set(&slots[source], 0, (size_t) run * sizeof(void *));
            done += run;
        }
    }
    
    private static void copy_in(void **slots, int size, int offset, int to, void **from, int length) {
        int mask = size - 1;
        int done = 0;
        while (done < length) {
            int target = (to + done + offset) & mask;
            int run = int.min(length - done, size - target);
            Memory.copy(&slots[target], &from[done], (size_t) run * sizeof(void *));
            done += run;
        }
    }
    
    // A child of a node of height 2 or more
    private unowned Node<G> child_of(Node<G> node, int height, int index) {
        if (node.children[index] == null) {
            Node<G> child = new Node<G>();
            ensure_storage(child, height - 1);
            node.children[index] = child;
        }
        
        return node.children[index];
    }
    
    private void ensure_storage(Node<G> node, int height) {
        if (height > 1) {
            if (node.children == null)
                node.children = new Node<G>[1 << node_bits];
        } else if (node.items == null) {
            // the leaves of a node of height 1, or the root that is the only leaf
            int leaves = (height == 1) ? 1 << node_bits : 1;
            assert(height == 1 || top == 0);
            node.items = new G[leaves << leaf_bits];
            node.leaf_offsets = new int[leaves];
        }
    }
    
    // Child index of a node: a node when the node is of height 2 or more; the node itself and the
    // number of the leaf when it is of height 1
    private unowned Node<G> descend(Node<G> node, int height, int index, out int leaf) {
        if (height > 1) {
            leaf = 0;
            
            return child_of(node, height, index);
        }
        
        leaf = index;
        
        return node;
    }
    
    // The slots of a leaf, which a node of height 1 (or the root of a list that is one leaf) holds
    private inline void **leaf_slots(Node<G> holder, int leaf) {
        return &raw(holder.items)[leaf << leaf_bits];
    }
    
    // Adds delta to the offset of a node (height 1 and more), or of a leaf of a node
    private inline void add_offset(Node<G> node, int height, int leaf, int delta, int mask) {
        if (height > 0)
            node.offset = (node.offset + delta) & mask;
        else
            node.leaf_offsets[leaf] = (node.leaf_offsets[leaf] + delta) & mask;
    }
    
    // Puts replacement at position index of the node (or of its leaf, at height 0) and returns what
    // was there
    private void *swap_at(Node<G> node, int height, int leaf, int index, void *replacement) {
        for (; height > 1; height--) {
            ensure_storage(node, height);
            int child_bits = child_bits(height);
            int slot = (index + node.offset) & ((1 << (child_bits + node_bits)) - 1);
            node = child_of(node, height, slot >> child_bits);
            index = slot & ((1 << child_bits) - 1);
        }
        
        int leaf_mask = (1 << leaf_bits) - 1;
        ensure_storage(node, height);
        if (height == 1) {
            int slot = (index + node.offset) & ((1 << (leaf_bits + node_bits)) - 1);
            leaf = slot >> leaf_bits;
            index = slot & leaf_mask;
        }
        
        void **slots = leaf_slots(node, leaf);
        int slot = (index + node.leaf_offsets[leaf]) & leaf_mask;
        void *old = slots[slot];
        slots[slot] = replacement;
        
        return old;
    }
    
    // The leaf that holds position index (the node above it and its number), the position of the
    // item in it, and how many items from there on (up to the end of the list) follow it in the leaf
    // one after the other.  That is up to the end of the leaf, and no further than the end of any
    // node on the way, where the next position is at the start of the next node (and not next in
    // the leaf, unless the offset is a multiple of the width).
    private unowned Node<G> leaf_at(int index, out int leaf, out int in_leaf, out int run) {
        unowned Node<G> node = root;
        int room = int.MAX;
        leaf = 0;
        for (int height = top; height > 0; height--) {
            int child_bits = child_bits(height);
            int slot = (index + node.offset) & ((1 << (child_bits + node_bits)) - 1);
            if (height > 1)
                node = node.children[slot >> child_bits];
            else
                leaf = slot >> child_bits;
            index = slot & ((1 << child_bits) - 1);
            int left = (1 << child_bits) - index;
            if (left < room)
                room = left;
        }
        
        in_leaf = index;
        run = room;
        
        return node;
    }
    
    // The slot of position in_leaf of a leaf
    private inline int leaf_slot(Node<G> holder, int leaf, int in_leaf) {
        return (leaf << leaf_bits) | ((in_leaf + holder.leaf_offsets[leaf]) & ((1 << leaf_bits) - 1));
    }
    
    // The path of the last search from the root to a leaf: at each height (0, the leaf, up to
    // top) the node (at height 0, the node above the leaf, and the number of the leaf in
    // finger_leaf), and the positions of the list finger_lo .. finger_hi - 1 that are in it one
    // after the other, from the position finger_at of the node on.  It holds while the list does
    // not change and finger_valid is set.
    private void *[] finger_node = new void *[TIERS];
    private int[] finger_lo = new int[TIERS];
    private int[] finger_hi = new int[TIERS];
    private int[] finger_at = new int[TIERS];
    private int finger_leaf = 0;
    private bool finger_valid = false;
    private int finger_stamp = 0;
    
    // The item at position, for a comparison (an unowned pointer).  The descent starts at the
    // lowest node of the finger that holds the position, and the finger follows it.
    private void *probe(int position) {
        int height = 0;
        if (finger_valid && finger_stamp == stamp) {
            while (height < top && (position < finger_lo[height] || position >= finger_hi[height]))
                height++;
        } else {
            height = top;
            finger_node[top] = root;
            finger_lo[top] = 0;
            finger_hi[top] = count;
            finger_at[top] = 0;
            finger_leaf = 0;
            finger_valid = true;
            finger_stamp = stamp;
        }
        
        unowned Node<G> node = (Node<G>) finger_node[height];
        int index = finger_at[height] + (position - finger_lo[height]);
        while (height > 0) {
            int child_bits = child_bits(height);
            int slot = (index + node.offset) & ((1 << (child_bits + node_bits)) - 1);
            index = slot & ((1 << child_bits) - 1);
            if (height > 1)
                node = node.children[slot >> child_bits];
            else
                finger_leaf = slot >> child_bits;
            // the positions of the child, as far as they are in the node above
            int lo = int.max(position - index, finger_lo[height]);
            int hi = int.min(position + (1 << child_bits) - index, finger_hi[height]);
            height--;
            finger_node[height] = node;
            finger_lo[height] = lo;
            finger_hi[height] = hi;
            finger_at[height] = index - (position - lo);
        }
        
        return raw(node.items)[leaf_slot(node, finger_leaf, index)];
    }
    
    // The first position from low on whose item is after item by cmp (or the size), for a list that
    // is sorted by cmp: the place a new item goes after the items equal to it.  The search starts
    // at low and steps further each time (galloping), so that an item that is close to low costs
    // little, then bisects.
    private int gallop_upper_bound(void *item, TieredListCompare cmp, int low) {
        int high = count;
        if (low >= high || cmp(probe(low), item) > 0)
            return low;
        
        int known_le = low;
        int step = 1;
        int probe_at = low + step;
        while (probe_at < high && cmp(probe(probe_at), item) <= 0) {
            known_le = probe_at;
            step <<= 1;
            probe_at = low + step;
        }
        if (probe_at > high)
            probe_at = high;
        
        int lo = known_le + 1;
        int hi = probe_at;
        while (lo < hi) {
            int mid = lo + (hi - lo) / 2;
            if (cmp(probe(mid), item) > 0)
                hi = mid;
            else
                lo = mid + 1;
        }
        
        return lo;
    }
    
    // The first position from low on whose item is after item by cmp, or the size: where item goes
    // in a list sorted by cmp, after the items equal to it.  It reads the items in the tree, without
    // taking references, and does not go down from the root for each.
    public int upper_bound(G item, TieredListCompare cmp, int low = 0) {
        assert(low >= 0 && low <= count);
        finger_valid = false;
        
        return gallop_upper_bound((void *) item, cmp, low);
    }
    
    public override G get(int index) {
        assert(index >= 0 && index < count);
        
        unowned Node<G> node = root;
        int leaf = 0;
        for (int height = top; height > 1; height--) {
            int child_bits = child_bits(height);
            int slot = (index + node.offset) & ((1 << (child_bits + node_bits)) - 1);
            node = node.children[slot >> child_bits];
            index = slot & ((1 << child_bits) - 1);
        }
        if (top > 0) {
            int slot = (index + node.offset) & ((1 << (leaf_bits + node_bits)) - 1);
            leaf = slot >> leaf_bits;
            index = slot & ((1 << leaf_bits) - 1);
        }
        
        return node.items[leaf_slot(node, leaf, index)];
    }
    
    // Moves the items at positions first .. first + length - 1 of the node (or of its leaf, at
    // height 0) one place to the right.  The item at the last of them is returned (an owned
    // pointer); the one at first is replaced by incoming.
    private void *shift_right(Node<G> node, int height, int leaf, int first, int length,
        void *incoming) {
        if (height == 0) {
            ensure_storage(node, 0);
            void **slots = leaf_slots(node, leaf);
            int mask = (1 << leaf_bits) - 1;
            int offset = node.leaf_offsets[leaf];
            void *outgoing = slots[(first + length - 1 + offset) & mask];
            move_slots(slots, mask + 1, offset, first, first + 1, length - 1);
            slots[(first + offset) & mask] = incoming;
            
            return outgoing;
        }
        
        ensure_storage(node, height);
        int child_bits = child_bits(height);
        int node_capacity = 1 << (child_bits + node_bits);
        int child_mask = (1 << child_bits) - 1;
        int child_count_mask = (1 << node_bits) - 1;
        int start = (first + node.offset) & (node_capacity - 1);
        int end = (start + length - 1) & (node_capacity - 1);
        int first_child = start >> child_bits;
        int last_child = end >> child_bits;
        int child_leaf;
        
        if (first_child == last_child && start + length - 1 < node_capacity) {
            unowned Node<G> child = descend(node, height, first_child, out child_leaf);
            
            return shift_right(child, height - 1, child_leaf, start & child_mask, length, incoming);
        }
        
        unowned Node<G> first_node = descend(node, height, first_child, out child_leaf);
        void *carry = shift_right(first_node, height - 1, child_leaf, start & child_mask,
            (1 << child_bits) - (start & child_mask), incoming);
        
        // the children the range covers completely: the item at the end of one moves to the
        // start of the next, and the rest move by changing the offset
        for (int ci = (first_child + 1) & child_count_mask; ci != last_child;
            ci = (ci + 1) & child_count_mask) {
            unowned Node<G> child = descend(node, height, ci, out child_leaf);
            void *outgoing = swap_at(child, height - 1, child_leaf, child_mask, carry);
            add_offset(child, height - 1, child_leaf, -1, child_mask);
            carry = outgoing;
        }
        
        unowned Node<G> last_node = descend(node, height, last_child, out child_leaf);
        
        return shift_right(last_node, height - 1, child_leaf, 0, (end & child_mask) + 1, carry);
    }
    
    // Moves the items at positions first .. first + length - 1 of the node one place to the left.
    // The item at first is returned (an owned pointer); the one at the last is replaced by
    // incoming.
    private void *shift_left(Node<G> node, int height, int leaf, int first, int length,
        void *incoming) {
        if (height == 0) {
            ensure_storage(node, 0);
            void **slots = leaf_slots(node, leaf);
            int mask = (1 << leaf_bits) - 1;
            int offset = node.leaf_offsets[leaf];
            void *outgoing = slots[(first + offset) & mask];
            move_slots(slots, mask + 1, offset, first + 1, first, length - 1);
            slots[(first + length - 1 + offset) & mask] = incoming;
            
            return outgoing;
        }
        
        ensure_storage(node, height);
        int child_bits = child_bits(height);
        int node_capacity = 1 << (child_bits + node_bits);
        int child_mask = (1 << child_bits) - 1;
        int child_count_mask = (1 << node_bits) - 1;
        int start = (first + node.offset) & (node_capacity - 1);
        int end = (start + length - 1) & (node_capacity - 1);
        int first_child = start >> child_bits;
        int last_child = end >> child_bits;
        int child_leaf;
        
        if (first_child == last_child && start + length - 1 < node_capacity) {
            unowned Node<G> child = descend(node, height, first_child, out child_leaf);
            
            return shift_left(child, height - 1, child_leaf, start & child_mask, length, incoming);
        }
        
        unowned Node<G> last_node = descend(node, height, last_child, out child_leaf);
        void *carry = shift_left(last_node, height - 1, child_leaf, 0, (end & child_mask) + 1,
            incoming);
        
        for (int ci = (last_child - 1) & child_count_mask; ci != first_child;
            ci = (ci - 1) & child_count_mask) {
            unowned Node<G> child = descend(node, height, ci, out child_leaf);
            void *outgoing = swap_at(child, height - 1, child_leaf, 0, carry);
            add_offset(child, height - 1, child_leaf, 1, child_mask);
            carry = outgoing;
        }
        
        unowned Node<G> first_node = descend(node, height, first_child, out child_leaf);
        
        return shift_left(first_node, height - 1, child_leaf, start & child_mask,
            (1 << child_bits) - (start & child_mask), carry);
    }
    
    private void insert_raw(int index, void *pointer) {
        if (count == capacity)
            grow_for(count + 1);

        stamp++;
        // at the back nothing moves
        if (index == count) {
            swap_at(root, top, 0, index, pointer);
            count++;

            return;
        }

        int mask = capacity - 1;
        if (index < count / 2) {
            // Put every item one place to the right by moving the start, then move the items
            // before the new one back
            add_offset(root, top, 0, -1, mask);
            shift_left(root, top, 0, 0, index + 1, pointer);
        } else {
            shift_right(root, top, 0, index, count - index + 1, pointer);
        }

        count++;
    }

    private void *remove_raw(int index) {
        stamp++;
        void *removed;
        if (index == count - 1) {
            removed = swap_at(root, top, 0, index, null);
        } else if (index < count / 2) {
            removed = shift_right(root, top, 0, 0, index + 1, null);
            add_offset(root, top, 0, 1, capacity - 1);
        } else {
            removed = shift_left(root, top, 0, index, count - index, null);
        }

        count--;

        return removed;
    }

    public override void insert(int index, G item) {
        assert(index >= 0 && index <= count);
        
        insert_raw(index, acquire(item));
    }
    
    // Nothing moves: the item goes into the slot after the last, straight into the leaf when the
    // list is one leaf
    public override bool add(G item) {
        void *pointer = acquire(item);
        if (count == capacity)
            grow_for(count + 1);
        
        stamp++;
        if (top == 0 && root.items != null)
            raw(root.items)[(count + root.leaf_offsets[0]) & ((1 << leaf_bits) - 1)] = pointer;
        else
            swap_at(root, top, 0, count, pointer);
        count++;
        
        return true;
    }
    
    public override G remove_at(int index) {
        assert(index >= 0 && index < count);
        
        return release(remove_raw(index));
    }
    
    public override void set(int index, G item) {
        assert(index >= 0 && index < count);
        
        // the old item is dropped with the reference that comes back
        release(swap_at(root, top, 0, index, acquire(item)));
    }
    
    public override void clear() {
        stamp++;
        set_layout_for(1);
        root = new Node<G>();
        count = 0;
    }
    
    // Goes through the leaves, as foreach() does
    public override int index_of(G item) {
        int mask = (1 << leaf_bits) - 1;
        int position = 0;
        while (position < count) {
            int leaf;
            int in_leaf;
            int run;
            unowned Node<G> holder = leaf_at(position, out leaf, out in_leaf, out run);
            if (run > count - position)
                run = count - position;
            
            int offset = holder.leaf_offsets[leaf];
            int base_slot = leaf << leaf_bits;
            for (int ctr = 0; ctr < run; ctr++) {
                if (equal_func(holder.items[base_slot | ((in_leaf + ctr + offset) & mask)], item))
                    return position + ctr;
            }
            
            position += run;
        }
        
        return -1;
    }
    
    public override bool contains(G item) {
        return index_of(item) >= 0;
    }
    
    public override bool remove(G item) {
        int index = index_of(item);
        if (index < 0)
            return false;
        
        remove_at(index);
        
        return true;
    }
    
    // The fewest entries for which remove_all() makes one pass over the list.  Below it, a search for each
    // entry costs less than looking up every item of the list
    private const int ONE_PASS_MIN = 32;
    
    // Adds the items after the last, in the order of the collection, all at once.  The default,
    // add() for each, does the same one at a time; it is not virtual, so this is reached through a
    // TieredList, not through Gee.Collection.
    public new bool add_all(Gee.Collection<G> collection) {
        if (collection.size == 0)
            return false;
        
        insert_all_at(count, collection);
        
        return true;
    }
    
    // For each item of the collection, removes the first item of the list that equals it, which is
    // what remove() does for each of them.  remove() searches from the start of the list every time,
    // so the cost is the sum of the distances of the items from the start: for items in the list's
    // order and spread through it, half the number removed times the number kept; in the reverse
    // order, half the number removed times the size of the list.  This finds every position in one
    // pass over the list and removes them together.
    public bool remove_all(Gee.Collection<G> collection) {
        if (!default_equal || collection.size < ONE_PASS_MIN || count == 0) {
            bool changed = false;
            foreach (G item in collection)
                changed = remove(item) || changed;
            
            return changed;
        }
        
        // how many times each item is to go
        Gee.HashMap<G, int> wanted = new Gee.HashMap<G, int>();
        foreach (G item in collection)
            wanted[item] = wanted.has_key(item) ? wanted[item] + 1 : 1;
        
        int[] indexes = new int[collection.size];
        int found = 0;
        int position = 0;
        this.foreach((item) => {
            if (wanted.has_key(item)) {
                indexes[found++] = position;
                int left = wanted[item] - 1;
                if (left > 0)
                    wanted[item] = left;
                else
                    wanted.unset(item);
                
                if (wanted.size == 0)
                    return false;
            }
            position++;
            
            return true;
        });
        
        if (found == 0)
            return false;
        
        indexes.resize(found);
        remove_indexes(indexes);
        
        return true;
    }
    
    // Goes through the leaves, not through the tree for each item.  The list must not change
    // while it does.
    public override bool foreach(Gee.ForallFunc<G> f) {
        int mask = (1 << leaf_bits) - 1;
        int position = 0;
        while (position < count) {
            int leaf;
            int in_leaf;
            int run;
            unowned Node<G> holder = leaf_at(position, out leaf, out in_leaf, out run);
            if (run > count - position)
                run = count - position;
            
            int offset = holder.leaf_offsets[leaf];
            int base_slot = leaf << leaf_bits;
            for (int ctr = 0; ctr < run; ctr++) {
                if (!f(holder.items[base_slot | ((in_leaf + ctr + offset) & mask)]))
                    return false;
            }
            
            position += run;
        }
        
        return true;
    }
    
    public override Gee.Iterator<G> iterator() {
        return new Iter<G>(this);
    }
    
    public override Gee.ListIterator<G> list_iterator() {
        return new Iter<G>(this);
    }
    
    public override Gee.List<G>? slice(int start, int stop) {
        assert(start >= 0 && start <= stop && stop <= count);
        
        TieredList<G> result = new TieredList<G>.with_layout(flat_bits, short_bits, fixed_leaf_bits,
            start_bits);
        for (int ctr = start; ctr < stop; ctr++)
            result.add(get(ctr));
        
        return result;
    }
    
    // Goes through the list by index, the way the iterator of Gee.ArrayList does.  It remembers the
    // leaf of the last item it read, and the positions that follow in it, until the list changes.
    private class Iter<G> : Object, Gee.Traversable<G>, Gee.Iterator<G>, Gee.BidirIterator<G>,
        Gee.ListIterator<G> {
        private TieredList<G> list;
        private int position = -1;
        private bool removed = false;
        private unowned Node<G>? holder = null;
        private int leaf = 0;
        // the positions leaf_start .. leaf_start + leaf_run - 1 are in the leaf from position
        // leaf_slot on
        private int leaf_start = 0;
        private int leaf_slot = 0;
        private int leaf_run = 0;
        private int leaf_stamp = 0;
        
        public Iter(TieredList<G> list) {
            this.list = list;
        }
        
        public bool next() {
            if (position + 1 >= list.count)
                return false;
            
            position++;
            removed = false;
            
            return true;
        }
        
        public bool has_next() {
            return position + 1 < list.count;
        }
        
        public bool first() {
            if (list.count == 0)
                return false;
            
            position = 0;
            removed = false;
            
            return true;
        }
        
        public bool has_previous() {
            return position > 0 || (position == 0 && removed);
        }
        
        public bool previous() {
            if (!has_previous())
                return false;
            
            if (removed)
                removed = false;
            else
                position--;
            
            return true;
        }
        
        public bool last() {
            if (list.count == 0)
                return false;
            
            position = list.count - 1;
            removed = false;
            
            return true;
        }
        
        public new G get() {
            assert(valid);
            
            if (holder == null || leaf_stamp != list.stamp || position < leaf_start
                || position >= leaf_start + leaf_run) {
                holder = list.leaf_at(position, out leaf, out leaf_slot, out leaf_run);
                leaf_start = position;
                leaf_stamp = list.stamp;
            }
            
            return holder.items[list.leaf_slot(holder, leaf, leaf_slot + position - leaf_start)];
        }
        
        public new void set(G item) {
            assert(valid);
            
            list.set(position, item);
        }
        
        public void remove() {
            assert(valid);
            
            list.remove_at(position);
            position--;
            removed = true;
        }
        
        public void add(G item) {
            assert(position >= -1 && position < list.count);
            
            position++;
            list.insert(position, item);
            removed = false;
        }
        
        public int index() {
            assert(valid);
            
            return position;
        }
        
        public bool valid {
            get { return position >= 0 && position < list.count && !removed; }
        }
        
        public bool read_only {
            get { return false; }
        }
        
        public bool foreach(Gee.ForallFunc<G> f) {
            if (valid && !f(get()))
                return false;
            
            while (next()) {
                if (!f(get()))
                    return false;
            }
            
            return true;
        }
    }
    
    // A buffer for the items that a shift of more than one place carries, for as many as the
    // largest run so far
    private void *[] spare = new void *[0];
    
    private static void copy_pointers(void **to, void **from, int count) {
        Memory.copy(to, from, (size_t) count * sizeof(void *));
    }
    
    // Moves the items of positions first .. first + length - 1 of the node right by k places: the
    // window gets the k items of carry, followed by its own items, and what no longer fits goes
    // back in carry (k items, in order).  Owned pointers throughout; tmp has room for k.
    private void shift_right_k(Node<G> node, int height, int leaf, int first, int length,
        void **carry, int k, void **tmp) {
        if (length == 0)
            return;
        
        if (height == 0) {
            ensure_storage(node, 0);
            void **slots = leaf_slots(node, leaf);
            int size = 1 << leaf_bits;
            int offset = node.leaf_offsets[leaf];
            if (k <= length) {
                copy_out(slots, size, offset, first + length - k, tmp, k, false);
                move_slots(slots, size, offset, first, first + k, length - k);
                copy_in(slots, size, offset, first, carry, k);
            } else {
                // the last k - length of carry pass through, followed by the whole window
                copy_pointers(tmp, &carry[length], k - length);
                copy_out(slots, size, offset, first, &tmp[k - length], length, false);
                copy_in(slots, size, offset, first, carry, length);
            }
            copy_pointers(carry, tmp, k);
            
            return;
        }
        
        ensure_storage(node, height);
        int child_bits = child_bits(height);
        int node_capacity = 1 << (child_bits + node_bits);
        int child_mask = (1 << child_bits) - 1;
        int child_count_mask = (1 << node_bits) - 1;
        int start = (first + node.offset) & (node_capacity - 1);
        int end = (start + length - 1) & (node_capacity - 1);
        int first_child = start >> child_bits;
        int last_child = end >> child_bits;
        
        int child_leaf;
        if (first_child == last_child && start + length - 1 < node_capacity) {
            unowned Node<G> child = descend(node, height, first_child, out child_leaf);
            shift_right_k(child, height - 1, child_leaf, start & child_mask, length, carry, k, tmp);
            
            return;
        }
        
        unowned Node<G> first_node = descend(node, height, first_child, out child_leaf);
        shift_right_k(first_node, height - 1, child_leaf, start & child_mask,
            (1 << child_bits) - (start & child_mask), carry, k, tmp);
        for (int ci = (first_child + 1) & child_count_mask; ci != last_child;
            ci = (ci + 1) & child_count_mask) {
            unowned Node<G> child = descend(node, height, ci, out child_leaf);
            rotate_in(child, height - 1, child_leaf, carry, k, tmp);
        }
        unowned Node<G> last_node = descend(node, height, last_child, out child_leaf);
        shift_right_k(last_node, height - 1, child_leaf, 0, (end & child_mask) + 1, carry, k, tmp);
    }
    
    // Moves the items of positions first .. first + length - 1 of the node left by k places: the
    // first k items of the window go out in carry, and the k items of carry follow its rest.
    private void shift_left_k(Node<G> node, int height, int leaf, int first, int length,
        void **carry, int k, void **tmp) {
        if (length == 0)
            return;
        
        if (height == 0) {
            ensure_storage(node, 0);
            void **slots = leaf_slots(node, leaf);
            int size = 1 << leaf_bits;
            int offset = node.leaf_offsets[leaf];
            if (k <= length) {
                copy_out(slots, size, offset, first, tmp, k, false);
                move_slots(slots, size, offset, first + k, first, length - k);
                copy_in(slots, size, offset, first + length - k, carry, k);
            } else {
                // the whole window goes out, followed by the first k - length of carry
                copy_out(slots, size, offset, first, tmp, length, false);
                copy_pointers(&tmp[length], carry, k - length);
                copy_in(slots, size, offset, first, &carry[k - length], length);
            }
            copy_pointers(carry, tmp, k);
            
            return;
        }
        
        ensure_storage(node, height);
        int child_bits = child_bits(height);
        int node_capacity = 1 << (child_bits + node_bits);
        int child_mask = (1 << child_bits) - 1;
        int child_count_mask = (1 << node_bits) - 1;
        int start = (first + node.offset) & (node_capacity - 1);
        int end = (start + length - 1) & (node_capacity - 1);
        int first_child = start >> child_bits;
        int last_child = end >> child_bits;
        
        int child_leaf;
        if (first_child == last_child && start + length - 1 < node_capacity) {
            unowned Node<G> child = descend(node, height, first_child, out child_leaf);
            shift_left_k(child, height - 1, child_leaf, start & child_mask, length, carry, k, tmp);
            
            return;
        }
        
        unowned Node<G> last_node = descend(node, height, last_child, out child_leaf);
        shift_left_k(last_node, height - 1, child_leaf, 0, (end & child_mask) + 1, carry, k, tmp);
        for (int ci = (last_child - 1) & child_count_mask; ci != first_child;
            ci = (ci - 1) & child_count_mask) {
            unowned Node<G> child = descend(node, height, ci, out child_leaf);
            rotate_out(child, height - 1, child_leaf, carry, k, tmp);
        }
        unowned Node<G> first_node = descend(node, height, first_child, out child_leaf);
        shift_left_k(first_node, height - 1, child_leaf, start & child_mask,
            (1 << child_bits) - (start & child_mask), carry, k, tmp);
    }
    
    // A node that the range covers completely: the k items of carry go in at its start and the
    // same number come out at its end, into carry.  With fewer than the node holds this is a
    // change of the offset and the items that change places.
    private void rotate_in(Node<G> child, int height, int leaf, void **carry, int k, void **tmp) {
        int child_capacity = 1 << (leaf_bits + height * node_bits);
        if (k < child_capacity) {
            for (int ctr = 0; ctr < k; ctr++)
                carry[ctr] = swap_at(child, height, leaf, child_capacity - k + ctr, carry[ctr]);
            add_offset(child, height, leaf, -k, child_capacity - 1);
        } else {
            copy_pointers(tmp, &carry[child_capacity], k - child_capacity);
            for (int ctr = 0; ctr < child_capacity; ctr++)
                tmp[k - child_capacity + ctr] = swap_at(child, height, leaf, ctr, carry[ctr]);
            copy_pointers(carry, tmp, k);
        }
    }
    
    private void rotate_out(Node<G> child, int height, int leaf, void **carry, int k, void **tmp) {
        int child_capacity = 1 << (leaf_bits + height * node_bits);
        if (k < child_capacity) {
            for (int ctr = 0; ctr < k; ctr++)
                carry[ctr] = swap_at(child, height, leaf, ctr, carry[ctr]);
            add_offset(child, height, leaf, k, child_capacity - 1);
        } else {
            for (int ctr = 0; ctr < child_capacity; ctr++)
                tmp[ctr] = swap_at(child, height, leaf, ctr, carry[k - child_capacity + ctr]);
            copy_pointers(&tmp[child_capacity], carry, k - child_capacity);
            copy_pointers(carry, tmp, k);
        }
    }
    
    // The items at positions lo .. hi - 1 of the node, taken out (the slots are left empty) or
    // put in, one run in each node that they are in
    private void take_range(Node<G> node, int height, int leaf, int lo, int hi, void *[] to,
        int to_start) {
        if (lo >= hi)
            return;
        
        if (height == 0) {
            ensure_storage(node, 0);
            copy_out(leaf_slots(node, leaf), 1 << leaf_bits, node.leaf_offsets[leaf], lo, &to[to_start],
                hi - lo, true);
            
            return;
        }
        
        ensure_storage(node, height);
        int child_bits = child_bits(height);
        int child_size = 1 << child_bits;
        int pos = lo;
        while (pos < hi) {
            int slot = (pos + node.offset) & ((1 << (child_bits + node_bits)) - 1);
            int in_child = slot & (child_size - 1);
            int run = int.min(hi - pos, child_size - in_child);
            int child_leaf;
            unowned Node<G> child = descend(node, height, slot >> child_bits, out child_leaf);
            take_range(child, height - 1, child_leaf, in_child, in_child + run, to, to_start + pos - lo);
            pos += run;
        }
    }
    
    private void put_range(Node<G> node, int height, int leaf, int lo, int hi, void *[] from,
        int from_start) {
        if (lo >= hi)
            return;
        
        if (height == 0) {
            ensure_storage(node, 0);
            copy_in(leaf_slots(node, leaf), 1 << leaf_bits, node.leaf_offsets[leaf], lo,
                &from[from_start], hi - lo);
            
            return;
        }
        
        ensure_storage(node, height);
        int child_bits = child_bits(height);
        int child_size = 1 << child_bits;
        int pos = lo;
        while (pos < hi) {
            int slot = (pos + node.offset) & ((1 << (child_bits + node_bits)) - 1);
            int in_child = slot & (child_size - 1);
            int run = int.min(hi - pos, child_size - in_child);
            int child_leaf;
            unowned Node<G> child = descend(node, height, slot >> child_bits, out child_leaf);
            put_range(child, height - 1, child_leaf, in_child, in_child + run, from,
                from_start + pos - lo);
            pos += run;
        }
    }
    
    // Takes every item out, in order
    private void *[] take_all() {
        void *[] all = new void *[count];
        take_range(root, top, 0, 0, count, all, 0);
        
        return all;
    }
    
    // Builds the tree (with at least needed items of room) from these items, which it owns.  The
    // tree is empty (take_all()); its nodes are used again unless it has to grow.
    private void load(void *[] items, int needed) {
        stamp++;
        if (capacity < needed) {
            set_layout_for(needed);
            root = new Node<G>();
        }
        
        put_range(root, top, 0, 0, items.length, items, 0);
        count = items.length;
    }
    
    private void grow_for(int needed) {
        load(take_all(), needed);
    }
    
    private void **spare_for(int k) {
        if (spare.length < k)
            spare = new void *[k];
        
        return spare;
    }
    
    // Inserts the k items at items, owned pointers, so that the first is at position index.  The
    // array is used as the carry of the shift and holds nothing of value after it.
    private void insert_run_raw(int index, void **items, int k) {
        if (count + k > capacity)
            grow_for(count + k);
        
        stamp++;
        void **tmp = spare_for(k);
        if (index < count / 2) {
            add_offset(root, top, 0, -k, capacity - 1);
            shift_left_k(root, top, 0, 0, index + k, items, k, tmp);
        } else {
            shift_right_k(root, top, 0, index, count - index + k, items, k, tmp);
        }
        
        count += k;
    }
    
    // Takes out the items at index .. index + length - 1 and returns them (owned pointers)
    private void *[] remove_run_raw(int index, int length) {
        stamp++;
        void *[] removed = new void *[length];
        void **tmp = spare_for(length);
        if (index < count / 2) {
            shift_right_k(root, top, 0, 0, index + length, removed, length, tmp);
            add_offset(root, top, 0, length, capacity - 1);
        } else {
            shift_left_k(root, top, 0, index, count - index, removed, length, tmp);
        }
        
        count -= length;
        
        return removed;
    }
    
    // With this many times fewer items than the list, a batch goes in or out by taking every
    // item out and building the tree again, which costs the same however many there are
    private const int REBUILD_RATIO = 64;
    
    // Inserts the items, the first at position index
    public void insert_all_at(int index, Gee.Collection<G> items) {
        assert(index >= 0 && index <= count);
        if (items.size == 0)
            return;
        
        void *[] pointers = new void *[items.size];
        int ctr = 0;
        foreach (G item in items)
            pointers[ctr++] = acquire(item);
        
        insert_run_raw(index, pointers, pointers.length);
    }
    
    // Removes length items from index
    public void remove_range(int index, int length) {
        assert(index >= 0 && length >= 0 && index + length <= count);
        if (length == 0)
            return;
        
        foreach (void *pointer in remove_run_raw(index, length))
            release(pointer);
    }
    
    // Inserts items[ctr] before the item that is at positions[ctr] in the list now, for all of
    // them at once.  The positions are in 0 .. size and do not decrease; items with the same
    // position go in in the order given.
    public void insert_many(int[] positions, Gee.List<G> items) {
        assert(positions.length == items.size);
        int total = items.size;
        if (total == 0)
            return;
        
        void *[] pointers = new void *[total];
        for (int ctr = 0; ctr < total; ctr++) {
            assert(positions[ctr] >= 0 && positions[ctr] <= count);
            assert(ctr == 0 || positions[ctr - 1] <= positions[ctr]);
            pointers[ctr] = acquire(items[ctr]);
        }
        
        insert_many_raw(positions, pointers);
    }
    
    // Inserts items, a batch sorted by cmp, into the list, which is sorted by cmp too: each item
    // after the items of the list equal to it, and the items of the batch in the order given.
    // Each is placed by upper_bound() from the place of the one before, with the search path kept
    // for the whole batch, and all go in as insert_many() puts them, without a list of the items.
    public void insert_sorted(G[] items, TieredListCompare cmp) {
        int total = items.length;
        if (total == 0)
            return;
        
        int[] positions = new int[total];
        void *[] pointers = new void *[total];
        finger_valid = false;
        // all of them after the last: nothing to search
        int low = (count == 0 || cmp(probe(count - 1), (void *) items[0]) <= 0) ? count : 0;
        for (int ctr = 0; ctr < total; ctr++) {
            low = gallop_upper_bound((void *) items[ctr], cmp, low);
            positions[ctr] = low;
            pointers[ctr] = acquire(items[ctr]);
        }
        
        insert_many_raw(positions, pointers);
    }
    
    // insert_many() of owned pointers
    private void insert_many_raw(int[] positions, void *[] pointers) {
        int total = pointers.length;
        if (top == 0 && count + total > capacity)
            grow_for(count + total);
        if (top == 0) {
            insert_flat(positions, pointers);
            
            return;
        }
        
        if (total * REBUILD_RATIO >= count) {
            void *[] before = take_all();
            void *[] merged = new void *[count + total];
            int from = 0;
            int into = 0;
            for (int ctr = 0; ctr < total; ctr++) {
                while (from < positions[ctr])
                    merged[into++] = before[from++];
                merged[into++] = pointers[ctr];
            }
            while (from < before.length)
                merged[into++] = before[from++];
            
            load(merged, merged.length);
            
            return;
        }
        
        // from the back, so that the positions of the ones before stay what they were
        int end = total;
        while (end > 0) {
            int start = end - 1;
            while (start > 0 && positions[start - 1] == positions[end - 1])
                start--;
            
            if (end - start == 1)
                insert_raw(positions[start], pointers[start]);
            else
                insert_run_raw(positions[start], &pointers[start], end - start);
            end = start;
        }
    }
    
    // The batch of insert_many(), when the list is one leaf with room for it: every item moves once.
    // The first split items go in by moving the items before them towards the front, the others by
    // moving the items after them towards the back, with the split where that moves fewest.
    private void insert_flat(int[] positions, void *[] pointers) {
        int total = pointers.length;
        int split = 0;
        int64 best = int64.MAX;
        for (int ctr = 0; ctr <= total; ctr++) {
            int64 moves = (ctr > 0 ? positions[ctr - 1] : 0) + (ctr < total ? count - positions[ctr] : 0);
            if (moves < best) {
                best = moves;
                split = ctr;
            }
        }
        
        stamp++;
        ensure_storage(root, 0);
        int size = capacity;
        int mask = size - 1;
        void **slots = leaf_slots(root, 0);
        // every item one place to the front for each of the first split: list item i is at i + split
        root.leaf_offsets[0] = (root.leaf_offsets[0] - split) & mask;
        int offset = root.leaf_offsets[0];
        
        // the items before positions[ctr] and after the one before move to the front by
        // split - ctr, and items[ctr] goes after them
        int start = 0;
        for (int ctr = 0; ctr < split; ctr++) {
            move_slots(slots, size, offset, start + split, start + ctr, positions[ctr] - start);
            slots[(positions[ctr] + ctr + offset) & mask] = pointers[ctr];
            start = positions[ctr];
        }
        
        // from the back: the items from positions[ctr] up to the next position move to the back by
        // ctr + 1 - split, and items[ctr] goes before them
        int end = count;
        for (int ctr = total - 1; ctr >= split; ctr--) {
            move_slots(slots, size, offset, positions[ctr] + split, positions[ctr] + ctr + 1,
                end - positions[ctr]);
            slots[(positions[ctr] + ctr + offset) & mask] = pointers[ctr];
            end = positions[ctr];
        }
        
        count += total;
    }
    
    // The batch of remove_indexes() when the list is one leaf, the same way: the items before the
    // split move towards the back, the ones after it towards the front
    private void remove_flat(int[] indexes) {
        int total = indexes.length;
        int split = 0;
        int64 best = int64.MAX;
        for (int ctr = 0; ctr <= total; ctr++) {
            int64 moves = (ctr > 0 ? indexes[ctr - 1] : 0) + (ctr < total ? count - indexes[ctr] : 0);
            if (moves < best) {
                best = moves;
                split = ctr;
            }
        }
        
        stamp++;
        ensure_storage(root, 0);
        int size = capacity;
        int mask = size - 1;
        void **slots = leaf_slots(root, 0);
        int offset = root.leaf_offsets[0];
        void *[] removed = new void *[total];
        for (int ctr = 0; ctr < total; ctr++)
            removed[ctr] = slots[(indexes[ctr] + offset) & mask];
        
        // from the back of the front part: the items after indexes[ctr - 1] and before indexes[ctr]
        // move to the back by split - ctr
        for (int ctr = split - 1; ctr >= 0; ctr--) {
            int start = (ctr > 0) ? indexes[ctr - 1] + 1 : 0;
            move_slots(slots, size, offset, start, start + split - ctr, indexes[ctr] - start);
        }
        for (int ctr = 0; ctr < split; ctr++)
            slots[(ctr + offset) & mask] = null;
        
        // the items after indexes[ctr] and before the next move to the front by ctr + 1 - split
        for (int ctr = split; ctr < total; ctr++) {
            int start = indexes[ctr] + 1;
            int end = (ctr + 1 < total) ? indexes[ctr + 1] : count;
            move_slots(slots, size, offset, start, start - (ctr + 1 - split), end - start);
        }
        for (int ctr = count - (total - split); ctr < count; ctr++)
            slots[(ctr + offset) & mask] = null;
        
        root.leaf_offsets[0] = (offset + split) & mask;
        count -= total;
        
        foreach (void *pointer in removed)
            release(pointer);
    }
    
    // Removes the items at these positions, which are in 0 .. size - 1 and increase
    public void remove_indexes(int[] indexes) {
        int total = indexes.length;
        if (total == 0)
            return;
        
        for (int ctr = 0; ctr < total; ctr++) {
            assert(indexes[ctr] >= 0 && indexes[ctr] < count);
            assert(ctr == 0 || indexes[ctr - 1] < indexes[ctr]);
        }
        
        if (top == 0) {
            remove_flat(indexes);
            
            return;
        }
        
        if (total * REBUILD_RATIO >= count) {
            void *[] before = take_all();
            void *[] kept = new void *[count - total];
            int next = 0;
            int into = 0;
            for (int ctr = 0; ctr < before.length; ctr++) {
                if (next < total && indexes[next] == ctr) {
                    release(before[ctr]);
                    next++;
                } else {
                    kept[into++] = before[ctr];
                }
            }
            
            load(kept, kept.length);
            
            return;
        }
        
        int end = total;
        while (end > 0) {
            int start = end - 1;
            while (start > 0 && indexes[start - 1] == indexes[start] - 1)
                start--;
            
            if (end - start == 1) {
                release(remove_raw(indexes[start]));
            } else {
                foreach (void *pointer in remove_run_raw(indexes[start], end - start))
                    release(pointer);
            }
            end = start;
        }
    }
}
