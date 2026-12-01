/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A list with O(1) access by index (three pointer hops) whose insert and remove cost about the
// same wherever they happen, instead of moving every item after the place.
//
// It is a tiered vector, as engineered in Bille, Christiansen, Ettienne and Goertz, "Fast Dynamic
// Arrays" (ESA 2017, arXiv:1711.00275).  The list is a tree of fixed height TIERS in which every
// node has WIDTH = 2^width_bits children (a leaf: WIDTH items).  A node holds the items of its
// subtree as a circular array: its logical position i is slot (i + offset) mod capacity of the
// concatenation of the logical positions of its children.  Moving a range of items one place
// to the right then costs, in each node, moving the items at the ends of the range and adding 1
// to the offset of each child that the range covers completely.
//
// The tree is built when it is needed and grows by rebuilding with twice the width when it is
// full, so the cost of that is spread over the inserts that fill it.  Nodes that have been
// emptied are not freed until the list is cleared.
//
// The items are owned references.  They are moved between slots as raw pointers, without taking
// and dropping a reference, so every slot holds either nothing or exactly one reference.
public class TieredList<G> : Gee.AbstractList<G> {
    private const int TIERS = 3;

    private class Node<G> {
        // Position 0 of the node is in this slot of its circular array
        public int offset = 0;
        // Inner nodes
        public Node<G>[]? children = null;
        // Leaves
        public G[]? items = null;
    }

    private int width_bits;
    private Node<G> root;
    private int count = 0;
    // for turning an item into an owned raw pointer and back
    private G[] scratch = new G[1];
    private Gee.EqualDataFunc<G> equal_func;
    
    public TieredList(owned Gee.EqualDataFunc<G>? equal_func = null) {
        this.with_width_bits(4, (owned) equal_func);
    }
    
    // The tree holds up to 2^(3 * width_bits) items before it grows.  A small width is for tests
    public TieredList.with_width_bits(int width_bits, owned Gee.EqualDataFunc<G>? equal_func = null) {
        assert(width_bits >= 1 && width_bits * TIERS <= 30);
        this.width_bits = width_bits;
        this.root = new Node<G>();
        this.equal_func = (owned) equal_func;
        if (this.equal_func == null)
            this.equal_func = Gee.Functions.get_equal_func_for(typeof(G));
    }
    
    public override int size {
        get { return count; }
    }
    
    public override bool read_only {
        get { return false; }
    }
    
    private inline int capacity {
        get { return 1 << (width_bits * TIERS); }
    }

    private inline void **raw(G[] array) {
        return (void **) &array[0];
    }

    private void *acquire(G? item) {
        scratch[0] = item;
        void *pointer = raw(scratch)[0];
        raw(scratch)[0] = null;

        return pointer;
    }

    private G release(void *pointer) {
        raw(scratch)[0] = pointer;
        G item = scratch[0];
        scratch[0] = null;

        return item;
    }

    private unowned Node<G> child_of(Node<G> node, int height, int index) {
        if (node.children[index] == null) {
            Node<G> child = new Node<G>();
            if (height > 1)
                child.children = new Node<G>[1 << width_bits];
            else
                child.items = new G[1 << width_bits];
            node.children[index] = child;
        }
        
        return node.children[index];
    }
    
    private void ensure_storage(Node<G> node, int height) {
        if (height > 0) {
            if (node.children == null)
                node.children = new Node<G>[1 << width_bits];
        } else if (node.items == null) {
            node.items = new G[1 << width_bits];
        }
    }

    // The leaf holding position index of the node, and the slot in it
    private void *swap_at(Node<G> node, int height, int index, void *replacement) {
        for (; height > 0; height--) {
            ensure_storage(node, height);
            int child_bits = width_bits * height;
            int slot = (index + node.offset) & ((1 << (child_bits + width_bits)) - 1);
            node = child_of(node, height, slot >> child_bits);
            index = slot & ((1 << child_bits) - 1);
        }

        ensure_storage(node, 0);
        void **slots = raw(node.items);
        int slot = (index + node.offset) & ((1 << width_bits) - 1);
        void *old = slots[slot];
        slots[slot] = replacement;

        return old;
    }

    public override G get(int index) {
        assert(index >= 0 && index < count);

        unowned Node<G> node = root;
        for (int height = TIERS - 1; height > 0; height--) {
            int child_bits = width_bits * height;
            int slot = (index + node.offset) & ((1 << (child_bits + width_bits)) - 1);
            node = node.children[slot >> child_bits];
            index = slot & ((1 << child_bits) - 1);
        }

        return node.items[(index + node.offset) & ((1 << width_bits) - 1)];
    }

    // Moves the items at positions first .. first + length - 1 of the node one place to the right.
    // The item at the last of them is returned (an owned pointer); the one at first is replaced
    // by incoming.
    private void *shift_right(Node<G> node, int height, int first, int length, void *incoming) {
        if (height == 0) {
            ensure_storage(node, 0);
            void **slots = raw(node.items);
            int mask = (1 << width_bits) - 1;
            int offset = node.offset;
            void *outgoing = slots[(first + length - 1 + offset) & mask];
            for (int ctr = length - 1; ctr >= 1; ctr--)
                slots[(first + ctr + offset) & mask] = slots[(first + ctr - 1 + offset) & mask];
            slots[(first + offset) & mask] = incoming;

            return outgoing;
        }

        ensure_storage(node, height);
        int child_bits = width_bits * height;
        int node_capacity = 1 << (child_bits + width_bits);
        int child_mask = (1 << child_bits) - 1;
        int child_count_mask = (1 << width_bits) - 1;
        int start = (first + node.offset) & (node_capacity - 1);
        int end = (start + length - 1) & (node_capacity - 1);
        int first_child = start >> child_bits;
        int last_child = end >> child_bits;

        if (first_child == last_child && start + length - 1 < node_capacity) {
            return shift_right(child_of(node, height, first_child), height - 1, start & child_mask,
                length, incoming);
        }

        void *carry = shift_right(child_of(node, height, first_child), height - 1,
            start & child_mask, (1 << child_bits) - (start & child_mask), incoming);

        // the children the range covers completely: the item at the end of one moves to the
        // start of the next, and the rest move by changing the offset
        for (int ci = (first_child + 1) & child_count_mask; ci != last_child;
            ci = (ci + 1) & child_count_mask) {
            unowned Node<G> child = child_of(node, height, ci);
            void *outgoing = swap_at(child, height - 1, child_mask, carry);
            child.offset = (child.offset - 1) & child_mask;
            carry = outgoing;
        }

        return shift_right(child_of(node, height, last_child), height - 1, 0, (end & child_mask) + 1,
            carry);
    }

    // Moves the items at positions first .. first + length - 1 of the node one place to the left.
    // The item at first is returned (an owned pointer); the one at the last is replaced by
    // incoming.
    private void *shift_left(Node<G> node, int height, int first, int length, void *incoming) {
        if (height == 0) {
            ensure_storage(node, 0);
            void **slots = raw(node.items);
            int mask = (1 << width_bits) - 1;
            int offset = node.offset;
            void *outgoing = slots[(first + offset) & mask];
            for (int ctr = 0; ctr < length - 1; ctr++)
                slots[(first + ctr + offset) & mask] = slots[(first + ctr + 1 + offset) & mask];
            slots[(first + length - 1 + offset) & mask] = incoming;

            return outgoing;
        }

        ensure_storage(node, height);
        int child_bits = width_bits * height;
        int node_capacity = 1 << (child_bits + width_bits);
        int child_mask = (1 << child_bits) - 1;
        int child_count_mask = (1 << width_bits) - 1;
        int start = (first + node.offset) & (node_capacity - 1);
        int end = (start + length - 1) & (node_capacity - 1);
        int first_child = start >> child_bits;
        int last_child = end >> child_bits;

        if (first_child == last_child && start + length - 1 < node_capacity) {
            return shift_left(child_of(node, height, first_child), height - 1, start & child_mask,
                length, incoming);
        }

        void *carry = shift_left(child_of(node, height, last_child), height - 1, 0,
            (end & child_mask) + 1, incoming);

        for (int ci = (last_child - 1) & child_count_mask; ci != first_child;
            ci = (ci - 1) & child_count_mask) {
            unowned Node<G> child = child_of(node, height, ci);
            void *outgoing = swap_at(child, height - 1, 0, carry);
            child.offset = (child.offset + 1) & child_mask;
            carry = outgoing;
        }

        return shift_left(child_of(node, height, first_child), height - 1, start & child_mask,
            (1 << child_bits) - (start & child_mask), carry);
    }

    private void insert_raw(int index, void *pointer) {
        if (count == capacity)
            grow();

        int mask = capacity - 1;
        if (index < count / 2) {
            // Put every item one place to the right by moving the start, then move the items
            // before the new one back
            root.offset = (root.offset - 1) & mask;
            shift_left(root, TIERS - 1, 0, index + 1, pointer);
        } else {
            shift_right(root, TIERS - 1, index, count - index + 1, pointer);
        }

        count++;
    }

    private void *remove_raw(int index) {
        void *removed;
        if (index < count / 2) {
            removed = shift_right(root, TIERS - 1, 0, index + 1, null);
            root.offset = (root.offset + 1) & (capacity - 1);
        } else {
            removed = shift_left(root, TIERS - 1, index, count - index, null);
        }

        count--;

        return removed;
    }

    public override void insert(int index, G item) {
        assert(index >= 0 && index <= count);
        
        insert_raw(index, acquire(item));
    }
    
    public override bool add(G item) {
        insert(count, item);
        
        return true;
    }
    
    public override G remove_at(int index) {
        assert(index >= 0 && index < count);
        
        return release(remove_raw(index));
    }
    
    public override void set(int index, G item) {
        assert(index >= 0 && index < count);
        
        // the old item is dropped with the reference that comes back
        release(swap_at(root, TIERS - 1, index, acquire(item)));
    }
    
    public override void clear() {
        root = new Node<G>();
        count = 0;
    }
    
    public override int index_of(G item) {
        for (int ctr = 0; ctr < count; ctr++) {
            if (equal_func(get(ctr), item))
                return ctr;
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
    
    public override bool foreach(Gee.ForallFunc<G> f) {
        for (int ctr = 0; ctr < count; ctr++) {
            if (!f(get(ctr)))
                return false;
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
        
        TieredList<G> result = new TieredList<G>();
        for (int ctr = start; ctr < stop; ctr++)
            result.add(get(ctr));
        
        return result;
    }
    
    // Goes through the list by index, the way the iterator of Gee.ArrayList does
    private class Iter<G> : Object, Gee.Traversable<G>, Gee.Iterator<G>, Gee.BidirIterator<G>,
        Gee.ListIterator<G> {
        private TieredList<G> list;
        private int position = -1;
        private bool removed = false;
        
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
            
            return list.get(position);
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
    
    // Builds the tree again with twice the width: eight times the capacity
    private void grow() {
        Node<G> old_root = root;
        int old_count = count;

        // take the items out of the old tree, in order
        void *[] taken = new void *[old_count];
        for (int ctr = 0; ctr < old_count; ctr++)
            taken[ctr] = swap_at(old_root, TIERS - 1, ctr, null);

        width_bits++;
        root = new Node<G>();
        count = 0;
        for (int ctr = 0; ctr < old_count; ctr++) {
            shift_right(root, TIERS - 1, ctr, 1, taken[ctr]);
            count++;
        }
    }
}
