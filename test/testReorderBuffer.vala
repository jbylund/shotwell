// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

const int PRODUCERS = 4;
const int64 TOTAL = 2000;

class Result : Object {
    public int64 sequence;

    public Result(int64 sequence) {
        this.sequence = sequence;
    }
}

void results_that_arrive_in_order_come_out_in_order() throws Error {
    var buffer = new ReorderBuffer<Result>();
    for (int64 i = 0; i < 5; i++)
        buffer.put(i, new Result(i));
    buffer.close(5);

    for (int64 i = 0; i < 5; i++)
        assert(buffer.take().sequence == i);
    assert(buffer.take() == null);
}

void results_that_arrive_out_of_order_come_out_in_order() throws Error {
    var buffer = new ReorderBuffer<Result>();
    buffer.put(3, new Result(3));
    buffer.put(1, new Result(1));
    buffer.put(0, new Result(0));
    buffer.put(2, new Result(2));
    buffer.close(4);

    for (int64 i = 0; i < 4; i++)
        assert(buffer.take().sequence == i);
    assert(buffer.take() == null);
}

void a_skipped_number_is_passed_over() throws Error {
    var buffer = new ReorderBuffer<Result>();
    buffer.put(0, new Result(0));
    buffer.skip(1);
    buffer.skip(2);
    buffer.put(3, new Result(3));
    buffer.close(4);

    assert(buffer.take().sequence == 0);
    assert(buffer.take().sequence == 3);
    assert(buffer.take() == null);
}

void take_waits_for_the_next_number() throws Error {
    var buffer = new ReorderBuffer<Result>();
    buffer.put(1, new Result(1));

    int64 taken_at_us = 0;
    int64 taken_sequence = -1;
    var thread = new Thread<bool>("consumer", () => {
        try {
            taken_sequence = buffer.take().sequence;
        } catch (Error err) {
            return false;
        }
        taken_at_us = get_monotonic_time();

        return true;
    });

    // 1 is there but 0 is not: the consumer has to wait
    Thread.usleep(200 * 1000);
    assert(taken_at_us == 0);

    int64 put_at_us = get_monotonic_time();
    buffer.put(0, new Result(0));
    assert(thread.join());
    assert(taken_at_us >= put_at_us);
    assert(taken_sequence == 0);
    assert(buffer.take().sequence == 1);
}

void close_wakes_a_consumer_that_waits_for_nothing() throws Error {
    var buffer = new ReorderBuffer<Result>();
    buffer.put(0, new Result(0));

    bool got_null = false;
    var thread = new Thread<bool>("consumer", () => {
        try {
            buffer.take();
            got_null = (buffer.take() == null);
        } catch (Error err) {
            return false;
        }

        return true;
    });

    Thread.usleep(100 * 1000);
    buffer.close(1);
    assert(thread.join());
    assert(got_null);
}

void a_window_holds_back_the_numbers_that_are_too_far_ahead() throws Error {
    var buffer = new ReorderBuffer<Result>(2);

    int64 put_at_us = 0;
    var thread = new Thread<bool>("producer", () => {
        try {
            // 0 and 1 are in the window; 2 is not until 0 has been taken
            buffer.put(2, new Result(2));
        } catch (Error err) {
            return false;
        }
        put_at_us = get_monotonic_time();

        return true;
    });

    Thread.usleep(200 * 1000);
    assert(put_at_us == 0);

    buffer.put(0, new Result(0));
    buffer.put(1, new Result(1));
    Thread.usleep(100 * 1000);
    assert(put_at_us == 0);

    int64 taken_at_us = get_monotonic_time();
    assert(buffer.take().sequence == 0);
    assert(thread.join());
    assert(put_at_us >= taken_at_us);
    assert(buffer.take().sequence == 1);
    assert(buffer.take().sequence == 2);
}

void a_number_that_arrives_twice_or_late_is_refused() throws Error {
    var buffer = new ReorderBuffer<Result>();
    buffer.put(0, new Result(0));

    try {
        buffer.put(0, new Result(0));
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.INVALID_ARGUMENT));
    }

    buffer.take();
    try {
        // 0 has been taken
        buffer.put(0, new Result(0));
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.INVALID_ARGUMENT));
    }

    buffer.close(1);
    try {
        // after the last number
        buffer.put(1, new Result(1));
        assert_not_reached();
    } catch (Error err) {
        assert(err.matches(IOError.quark(), IOError.INVALID_ARGUMENT));
    }
}

void abort_wakes_a_consumer_and_a_producer_with_the_error() throws Error {
    var buffer = new ReorderBuffer<Result>(1);

    string? consumer_message = null;
    string? producer_message = null;
    var consumer = new Thread<bool>("consumer", () => {
        try {
            buffer.take();
        } catch (Error err) {
            consumer_message = err.message;
            return err.matches(IOError.quark(), IOError.CANCELLED);
        }

        return false;
    });
    var producer = new Thread<bool>("producer", () => {
        try {
            // outside the window of 1 while 0 is not taken
            buffer.put(5, new Result(5));
        } catch (Error err) {
            producer_message = err.message;
            return err.matches(IOError.quark(), IOError.CANCELLED);
        }

        return false;
    });

    Thread.usleep(200 * 1000);
    buffer.abort(new IOError.CANCELLED("stop"));
    assert(consumer.join());
    assert(producer.join());
    assert(consumer_message == "stop");
    assert(producer_message == "stop");

    try {
        buffer.take();
        assert_not_reached();
    } catch (Error err) {
        assert(err.message == "stop");
    }
}

void many_threads_put_in_any_order_and_the_consumer_sees_them_in_order() throws Error {

    // the numbers are handed to the threads in order, as a work queue does it
    var buffer = new ReorderBuffer<Result>(PRODUCERS * 2);
    var next_number = new int64[1];
    var mutex = Mutex();

    var producers = new Thread<bool>[PRODUCERS];
    for (int p = 0; p < PRODUCERS; p++) {
        producers[p] = new Thread<bool>("producer", () => {
            try {
                for (;;) {
                    mutex.lock();
                    int64 sequence = next_number[0]++;
                    mutex.unlock();

                    if (sequence >= TOTAL)
                        break;

                    // some of the work takes longer than the work that follows it
                    if ((sequence % 7) == 0)
                        Thread.usleep(300);

                    if ((sequence % 11) == 0)
                        buffer.skip(sequence);
                    else
                        buffer.put(sequence, new Result(sequence));
                }
            } catch (Error err) {
                return false;
            }

            return true;
        });
    }

    int64 count = 0;
    int64 last = -1;
    bool in_order = true;
    var consumer = new Thread<bool>("consumer", () => {
        try {
            for (;;) {
                Result? result = buffer.take();
                if (result == null)
                    break;

                if (result.sequence <= last)
                    in_order = false;
                last = result.sequence;
                count++;
            }
        } catch (Error err) {
            return false;
        }

        return true;
    });

    foreach (Thread<bool> producer in producers)
        assert(producer.join());
    buffer.close(TOTAL);
    assert(consumer.join());

    assert(in_order);
    // every number that is not a multiple of 11 came out
    int64 expected = 0;
    for (int64 i = 0; i < TOTAL; i++) {
        if ((i % 11) != 0)
            expected++;
    }
    assert(count == expected);
}

int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/in-order", () => { try { results_that_arrive_in_order_come_out_in_order(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/out-of-order", () => { try { results_that_arrive_out_of_order_come_out_in_order(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/skip", () => { try { a_skipped_number_is_passed_over(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/take-waits", () => { try { take_waits_for_the_next_number(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/close-wakes", () => { try { close_wakes_a_consumer_that_waits_for_nothing(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/window", () => { try { a_window_holds_back_the_numbers_that_are_too_far_ahead(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/refused", () => { try { a_number_that_arrives_twice_or_late_is_refused(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/abort", () => { try { abort_wakes_a_consumer_and_a_producer_with_the_error(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/many-threads", () => { try { many_threads_put_in_any_order_and_the_consumer_sees_them_in_order(); } catch (Error e) { assert_not_reached(); } });

    return Test.run();
}
