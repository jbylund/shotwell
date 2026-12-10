/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

//
// DataSet
//
// A DataSet is a collection class used for internal implementations of DataCollection
// and its children.  It may be of use to other classes, however.
//
// The general purpose of DataSet is to provide low-cost implementations of various collection
// operations at a cost of internally maintaining its objects in more than one simple collection.
// contains(), for example, can return a result with hash-table performance while notions of
// ordering are maintained by a SortedList.  The cost is in adding and removing objects (in general,
// there are others).
//
// Because this class has no signalling mechanisms and does not manipulate DataObjects in ways
// they expect to be manipulated (these features are performed by DataCollection), it's probably
// best not to use this class.  Even in cases of building a list of DataObjects for some quick
// operation is probably best done by a Gee.ArrayList.
//

// ComparatorPredicate is used to determine if a re-sort operation is necessary; it has no
// effect on adding a DataObject to a DataSet in sorted order.
public delegate bool ComparatorPredicate(DataObject object, Alteration alteration);

public class DataSet {
    private SortedList<DataObject> list = new SortedList<DataObject>();
    // Null if the set does not keep one: a DataCollection finds out whether it holds an object from
    // the object's membership (see DataObject.is_member_of), so it needs no second copy of its
    // objects in a hash set.
    private Gee.HashSet<DataObject>? hash_set = null;
    private unowned Comparator user_comparator = null;
    private unowned ComparatorPredicate? comparator_predicate = null;
    private bool descending = false;
    // Objects altered in a way that moves them, whose place is looked for when the order is next used (see
    // defer_resort()), and whether any of them moved when it was.
    private Gee.HashSet<DataObject>? unsorted = null;
    private bool moved_when_settled = false;
    
    public DataSet(bool keep_hash_set = true) {
        if (keep_hash_set)
            hash_set = new Gee.HashSet<DataObject>();
        
        reset_comparator();
    }
    
    private int64 order_added_comparator(void *a, void *b) {
        return ((DataObject *) a)->internal_get_ordinal() - ((DataObject *) b)->internal_get_ordinal();
    }
    
    private bool order_added_predicate(DataObject object, Alteration alteration) {
        // ordinals don't change (shouldn't change!) while a part of the DataSet
        return false;
    }
    
    private int64 comparator_wrapper(void *a, void *b) {
        if (a == b)
            return 0;
        
        // use the order-added comparator if the user's compare returns equal, to stabilize the
        // sort
        int64 result = 0;
        
        if (user_comparator != null)
            result = user_comparator(a, b);
            
        if (result == 0)
            result = order_added_comparator(a, b);
        
        // Reverse the entire result (user comparison and the order-added fallback
        // alike) so that descending is the exact reverse of ascending, including
        // for items the user comparator considers equal.  Reversing only the user
        // comparator would leave the fallback pointing the wrong way for ties.
        if (descending)
            result = -result;
        
        assert(result != 0);
        
        return result;
    }
    
    // Only for a DataSet that keeps a hash set.
    public bool contains(DataObject object) {
        assert(hash_set != null);
        
        return hash_set.contains(object);
    }
    
    public inline int get_count() {
        return list.get_count();
    }
    
    // Puts the objects that defer_resort() has left where the comparator puts them. Everything that reads or changes
    // the order does this first, so the order is never seen out of place.
    private void settle() {
        if (unsorted == null)
            return;
        
        Gee.HashSet<DataObject> objects = unsorted;
        unsorted = null;
        if (list.resort_items(objects))
            moved_when_settled = true;
    }
    
    // Like resort_object(), but the object is put in its place when the order is next used, together with every other
    // object deferred until then: one pass over the list instead of one for each object.
    public void defer_resort(DataObject object, Alteration? alteration) {
        if (comparator_predicate != null && alteration != null && !comparator_predicate(object, alteration))
            return;
        
        if (unsorted == null)
            unsorted = new Gee.HashSet<DataObject>();
        
        unsorted.add(object);
    }
    
    // Settles what defer_resort() has left. Returns true if any object has moved since the last call.
    public bool resort_deferred() {
        settle();
        
        bool moved = moved_when_settled;
        moved_when_settled = false;
        
        return moved;
    }
    
    public void reset_comparator() {
        unsorted = null;
        user_comparator = null;
        comparator_predicate = order_added_predicate;
        descending = false;
        list.resort(order_added_comparator);
    }
    
    public unowned Comparator get_comparator() {
        return user_comparator;
    }
    
    public unowned ComparatorPredicate get_comparator_predicate() {
        return comparator_predicate;
    }
    
    // Returns false if the objects were already in the order asked for and nothing was done. The
    // objects are kept sorted by the comparator while they are in the set, so the same comparator
    // and direction need no sorting, and the same comparator in the opposite direction needs only
    // a reversal: comparator_wrapper() reverses its whole result, ties included, when descending.
    // A comparator is identified by its function pointer. Vala makes the pointer of a delegate to a
    // static method in each source file that uses it, so one comparator passed from two files is taken
    // for two comparators and sorted as before, but two comparators are never taken for one.
    //
    // A SortKey, if there is one, is the number the comparator orders by first (see SortKey). Then
    // the objects are sorted by it, which costs less than the comparisons of a merge sort.
    public bool set_comparator(Comparator user_comparator, ComparatorPredicate? comparator_predicate,
        bool descending = false, SortKey? sort_key = null) {
        settle();
        
        bool same_comparator = (this.user_comparator == user_comparator);
        bool same_direction = (this.descending == descending);
        
        this.user_comparator = user_comparator;
        this.comparator_predicate = comparator_predicate;
        this.descending = descending;
        
        if (same_comparator) {
            if (same_direction)
                return false;
            
            list.reverse();
            
            return true;
        }
        
        if (sort_key != null)
            list.resort_by_key(comparator_wrapper, sort_key, descending);
        else
            list.resort(comparator_wrapper);
        
        return true;
    }
    
    public bool is_descending() {
        return descending;
    }
    
    public Gee.List<DataObject> get_all() {
        settle();
        
        return list.read_only_view_as_list;
    }
    
    // Makes this set hold exactly these objects, which must already be in this set's order.
    public void replace_with_sorted(Gee.ArrayList<DataObject> sorted) {
        unsorted = null;
        list.replace_with_sorted(sorted);
        hash_set.clear();
        hash_set.add_all(sorted);
    }
    
    public DataSet copy() {
        settle();
        
        DataSet clone = new DataSet();
        clone.list = list.copy();
        if (hash_set != null) {
            clone.hash_set.add_all(hash_set);
        } else {
            Gee.List<DataObject> all = list.read_only_view_as_list;
            int count = all.size;
            for (int ctr = 0; ctr < count; ctr++)
                clone.hash_set.add(all.get(ctr));
        }
        
        return clone;
    }
    
    public DataObject? get_at(int index) {
        settle();
        
        return list.get_at(index);
    }
    
    public int index_of(DataObject object) {
        settle();
        
        return list.locate(object, false);
    }
    
    // DataObject's ordinal should be set before adding.
    public bool add(DataObject object) {
        settle();
        
        if (!list.add(object))
            return false;
        
        if (hash_set != null && !hash_set.add(object)) {
            // attempt to back out of previous operation
            list.remove(object);
            
            return false;
        }
        
        return true;
    }
    
    // DataObjects' ordinals should be set before adding.
    public bool add_many(Gee.Collection<DataObject> objects) {
        int count = objects.size;
        if (count == 0)
            return true;
        
        settle();
        
        if (!list.add_all(objects))
            return false;
        
        if (hash_set != null && !hash_set.add_all(objects)) {
            // back out previous operation
            list.remove_all(objects);
            
            return false;
        }
        
        return true;
    }
    
    public bool remove(DataObject object) {
        settle();
        
        bool success = true;
        
        if (!list.remove(object))
            success = false;
        
        if (hash_set != null && !hash_set.remove(object))
            success = false;
        
        return success;
    }
    
    public void clear() {
        unsorted = null;
        list.clear();
        hash_set.clear();
    }
    
    public bool remove_many(Gee.Collection<DataObject> objects) {
        settle();
        
        bool success = true;
        
        if (!list.remove_all(objects))
            success = false;
        
        if (hash_set != null && !hash_set.remove_all(objects))
            success = false;
        
        return success;
    }
    
    // Returns true if the item has moved.
    public bool resort_object(DataObject object, Alteration? alteration) {
        settle();
        
        if (comparator_predicate != null && alteration != null
            && !comparator_predicate(object, alteration)) {
            return false;
        }
        
        return list.resort_item(object);
    }
}

