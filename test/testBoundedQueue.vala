// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

const int PRODUCERS = 4;
const int CONSUMERS = 3;
const int PER_PRODUCER = 500;

class Item : Object {
    public int producer;
    public int value;

    public Item(int producer, int value) {
        this.producer = producer;
        this.value = value;
    }
}

void hands_out_the_items_in_the_order_they_were_put() throws Error {
    var queue = new BoundedQueue<Item>(10);
    for (int i = 0; i < 5; i++)
        queue.put(new Item(0, i));
    assert(queue.size == 5);

    for (int i = 0; i < 5; i++) {
        Item? item = queue.take();
        assert(item != null);
        assert(item.value == i);
    }
    assert(queue.size == 0);
}

void put_blocks_while_the_queue_is_full() throws Error {
    var queue = new BoundedQueue<Item>(2);
    queue.put(new Item(0, 1));
    queue.put(new Item(0, 2));

    int64 put_at_us = 0;
    var thread = new Thread<bool>("producer", () => {
        try {
            queue.put(new Item(0, 3));
        } catch (Error err) {
            return false;
        }
        put_at_us = get_monotonic_time();

        return true;
    });

    // full: the third put has to wait
    Thread.usleep(200 * 1000);
    assert(put_at_us == 0);
    assert(queue.size == 2);

    int64 taken_at_us = get_monotonic_time();
    Item? first = queue.take();
    assert(first.value == 1);
    assert(thread.join());
    assert(put_at_us >= taken_at_us);
    assert(queue.size == 2);
}

void take_blocks_while_the_queue_is_empty() throws Error {
    var queue = new BoundedQueue<Item>(2);

    int64 taken_at_us = 0;
    int taken_value = -1;
    var thread = new Thread<bool>("consumer", () => {
        try {
            Item? item = queue.take();
            taken_value = item.value;
        } catch (Error err) {
            return false;
        }
        taken_at_us = get_monotonic_time();

        return true;
    });

    Thread.usleep(200 * 1000);
    assert(taken_at_us == 0);

    int64 put_at_us = get_monotonic_time();
    queue.put(new Item(0, 42));
    assert(thread.join());
    assert(taken_at_us >= put_at_us);
    assert(taken_value == 42);
}

void a_closed_queue_hands_out_what_is_left_then_null() throws Error {
    var queue = new BoundedQueue<Item>(10);
    queue.put(new Item(0, 1));
    queue.put(new Item(0, 2));
    queue.close();

    assert(queue.take().value == 1);
    assert(queue.take().value == 2);
    assert(queue.take() == null);
    assert(queue.take() == null);
}

void close_wakes_a_consumer_that_waits() throws Error {
    var queue = new BoundedQueue<Item>(10);

    bool got_null = false;
    var thread = new Thread<bool>("consumer", () => {
        try {
            got_null = (queue.take() == null);
        } catch (Error err) {
            return false;
        }

        return true;
    });

    Thread.usleep(100 * 1000);
    queue.close();
    assert(thread.join());
    assert(got_null);
}

void put_after_close_throws() throws Error {
    var queue = new BoundedQueue<Item>(10);
    queue.close();

    try {
        queue.put(new Item(0, 1));
        assert_not_reached();
    } catch (IOError err) {
        assert(err is IOError.CLOSED);
    }
}

void abort_wakes_a_producer_and_a_consumer_with_the_error() throws Error {
    var full = new BoundedQueue<Item>(1);
    full.put(new Item(0, 1));
    var empty = new BoundedQueue<Item>(1);

    string? producer_message = null;
    string? consumer_message = null;
    var producer = new Thread<bool>("producer", () => {
        try {
            full.put(new Item(0, 2));
        } catch (Error err) {
            producer_message = err.message;
            return err.matches(IOError.quark(), IOError.CANCELLED);
        }

        return false;
    });
    var consumer = new Thread<bool>("consumer", () => {
        try {
            empty.take();
        } catch (Error err) {
            consumer_message = err.message;
            return err.matches(IOError.quark(), IOError.CANCELLED);
        }

        return false;
    });

    Thread.usleep(200 * 1000);
    full.abort(new IOError.CANCELLED("stop"));
    empty.abort(new IOError.CANCELLED("stop"));

    assert(producer.join());
    assert(consumer.join());
    assert(producer_message == "stop");
    assert(consumer_message == "stop");
}

void after_abort_everything_throws_and_the_items_are_dropped() throws Error {
    var queue = new BoundedQueue<Item>(10);
    queue.put(new Item(0, 1));
    queue.abort(new IOError.FAILED("first"));
    // the first error is the one that is kept
    queue.abort(new IOError.CANCELLED("second"));
    assert(queue.size == 0);

    try {
        queue.take();
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.FAILED));
        assert(err.message == "first");
    }

    try {
        queue.put(new Item(0, 2));
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.FAILED));
    }
}

void many_producers_and_consumers_lose_nothing_and_keep_each_producers_order() throws Error {

    var queue = new BoundedQueue<Item>(8);
    var mutex = Mutex();
    var seen = new int[PRODUCERS];
    var count = 0;
    bool in_order = true;

    var consumers = new Thread<bool>[CONSUMERS];
    for (int c = 0; c < CONSUMERS; c++) {
        consumers[c] = new Thread<bool>("consumer", () => {
            var last = new int[PRODUCERS];
            for (int p = 0; p < PRODUCERS; p++)
                last[p] = -1;

            try {
                for (;;) {
                    Item? item = queue.take();
                    if (item == null)
                        break;

                    // one consumer sees the items of one producer in the order they were put
                    if (item.value <= last[item.producer])
                        in_order = false;
                    last[item.producer] = item.value;

                    mutex.lock();
                    seen[item.producer]++;
                    count++;
                    mutex.unlock();
                }
            } catch (Error err) {
                return false;
            }

            return true;
        });
    }

    var producers = new Thread<bool>[PRODUCERS];
    for (int p = 0; p < PRODUCERS; p++) {
        int id = p;
        producers[p] = new Thread<bool>("producer", () => {
            try {
                for (int i = 0; i < PER_PRODUCER; i++)
                    queue.put(new Item(id, i));
            } catch (Error err) {
                return false;
            }

            return true;
        });
    }

    foreach (Thread<bool> producer in producers)
        assert(producer.join());
    queue.close();
    foreach (Thread<bool> consumer in consumers)
        assert(consumer.join());

    assert(count == PRODUCERS * PER_PRODUCER);
    for (int p = 0; p < PRODUCERS; p++)
        assert(seen[p] == PER_PRODUCER);
    assert(in_order);
}

int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/fifo", () => { try { hands_out_the_items_in_the_order_they_were_put(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/put-blocks-when-full", () => { try { put_blocks_while_the_queue_is_full(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/take-blocks-when-empty", () => { try { take_blocks_while_the_queue_is_empty(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/close-drains-then-null", () => { try { a_closed_queue_hands_out_what_is_left_then_null(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/close-wakes-a-consumer", () => { try { close_wakes_a_consumer_that_waits(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/put-after-close", () => { try { put_after_close_throws(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/abort-wakes-waiters", () => { try { abort_wakes_a_producer_and_a_consumer_with_the_error(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/after-abort", () => { try { after_abort_everything_throws_and_the_items_are_dropped(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/many-threads", () => { try { many_producers_and_consumers_lose_nothing_and_keep_each_producers_order(); } catch (Error e) { assert_not_reached(); } });

    return Test.run();
}
