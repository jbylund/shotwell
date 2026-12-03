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

void hands_out_the_items_in_the_order_they_were_put() {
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

void put_blocks_while_the_queue_is_full() {
    var queue = new BoundedQueue<Item>(2);
    queue.put(new Item(0, 1));
    queue.put(new Item(0, 2));

    int64 put_at_us = 0;
    var thread = new Thread<bool>("producer", () => {
        queue.put(new Item(0, 3));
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

void take_blocks_while_the_queue_is_empty() {
    var queue = new BoundedQueue<Item>(2);

    int64 taken_at_us = 0;
    int taken_value = -1;
    var thread = new Thread<bool>("consumer", () => {
        Item? item = queue.take();
        taken_value = item.value;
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

void a_closed_queue_hands_out_what_is_left_then_null() {
    var queue = new BoundedQueue<Item>(10);
    queue.put(new Item(0, 1));
    queue.put(new Item(0, 2));
    queue.close();

    assert(queue.take().value == 1);
    assert(queue.take().value == 2);
    assert(queue.take() == null);
    assert(queue.take() == null);
}

void close_wakes_a_consumer_that_waits() {
    var queue = new BoundedQueue<Item>(10);

    bool got_null = false;
    var thread = new Thread<bool>("consumer", () => {
        got_null = (queue.take() == null);

        return true;
    });

    Thread.usleep(100 * 1000);
    queue.close();
    assert(thread.join());
    assert(got_null);
}

// A put after close() is a mistake of the producer: the process stops
void put_after_close_stops_the_process() {
    if (Test.subprocess()) {
        var queue = new BoundedQueue<Item>(10);
        queue.close();
        queue.put(new Item(0, 1));

        return;
    }
    Test.trap_subprocess(null, 0, TestSubprocessFlags.DEFAULT);
    Test.trap_assert_failed();
}

void many_producers_and_consumers_lose_nothing_and_keep_each_producers_order() {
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

            return true;
        });
    }

    var producers = new Thread<bool>[PRODUCERS];
    for (int p = 0; p < PRODUCERS; p++) {
        int id = p;
        producers[p] = new Thread<bool>("producer", () => {
            for (int i = 0; i < PER_PRODUCER; i++)
                queue.put(new Item(id, i));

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
    Test.add_func("/fifo", hands_out_the_items_in_the_order_they_were_put);
    Test.add_func("/put-blocks-when-full", put_blocks_while_the_queue_is_full);
    Test.add_func("/take-blocks-when-empty", take_blocks_while_the_queue_is_empty);
    Test.add_func("/close-drains-then-null", a_closed_queue_hands_out_what_is_left_then_null);
    Test.add_func("/close-wakes-a-consumer", close_wakes_a_consumer_that_waits);
    Test.add_func("/put-after-close", put_after_close_stops_the_process);
    Test.add_func("/many-threads", many_producers_and_consumers_lose_nothing_and_keep_each_producers_order);

    return Test.run();
}
