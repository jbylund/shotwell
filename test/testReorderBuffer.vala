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

void take_waits_for_the_next_number() throws Error {
    var buffer = new ReorderBuffer<Result>();
    buffer.put(1, new Result(1));

    int64 taken_at_us = 0;
    int64 taken_sequence = -1;
    var thread = new Thread<bool>("consumer", () => {
        taken_sequence = buffer.take().sequence;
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

void take_until_gives_up_at_the_deadline_and_takes_what_arrives_before_it() throws Error {
    var buffer = new ReorderBuffer<Result>();
    bool timed_out;
    
    // nothing there: it waits until the deadline
    int64 start_us = get_monotonic_time();
    Result? none = buffer.take_until(start_us + 150 * 1000, out timed_out);
    int64 waited_us = get_monotonic_time() - start_us;
    assert(none == null);
    assert(timed_out);
    assert(waited_us >= 140 * 1000);
    assert(waited_us < 2 * 1000 * 1000);
    
    // already there: no wait, even with a deadline that has passed
    buffer.put(0, new Result(0));
    Result? first = buffer.take_until(start_us, out timed_out);
    assert(first != null && first.sequence == 0);
    assert(!timed_out);
    
    // arrives before the deadline
    var thread = new Thread<bool>("producer", () => {
        Thread.usleep(100 * 1000);
        buffer.put(1, new Result(1));
        
        return true;
    });
    Result? second = buffer.take_until(get_monotonic_time() + 3 * 1000 * 1000, out timed_out);
    assert(thread.join());
    assert(second != null && second.sequence == 1);
    assert(!timed_out);
    
    // after the last number: null, and not a time out
    buffer.close(2);
    Result? end = buffer.take_until(get_monotonic_time() + 1000 * 1000, out timed_out);
    assert(end == null);
    assert(!timed_out);
}

void close_wakes_a_consumer_that_waits_for_nothing() throws Error {
    var buffer = new ReorderBuffer<Result>();
    buffer.put(0, new Result(0));

    bool got_null = false;
    var thread = new Thread<bool>("consumer", () => {
        buffer.take();
        got_null = (buffer.take() == null);

        return true;
    });

    Thread.usleep(100 * 1000);
    buffer.close(1);
    assert(thread.join());
    assert(got_null);
}

void wait_for_room_holds_back_the_numbers_that_are_too_far_ahead() throws Error {
    var buffer = new ReorderBuffer<Result>();

    // 0 and 1 are in a room of 2; 2 is not until 0 has been taken
    buffer.wait_for_room(0, 2);
    buffer.wait_for_room(1, 2);

    int64 room_at_us = 0;
    var thread = new Thread<bool>("dispatcher", () => {
        buffer.wait_for_room(2, 2);
        room_at_us = get_monotonic_time();

        return true;
    });

    buffer.put(0, new Result(0));
    buffer.put(1, new Result(1));
    Thread.usleep(200 * 1000);
    assert(room_at_us == 0);

    int64 taken_at_us = get_monotonic_time();
    assert(buffer.take().sequence == 0);
    assert(thread.join());
    assert(room_at_us >= taken_at_us);
    buffer.put(2, new Result(2));
    assert(buffer.take().sequence == 1);
    assert(buffer.take().sequence == 2);
}

// A number that arrives twice, after it was taken, or after the last one is a mistake of the caller: the
// process stops
void a_number_that_arrives_twice_or_late_stops_the_process() {
    string[] cases = { "twice", "taken", "after-last" };
    foreach (string name in cases) {
        if (Test.subprocess()) {
            var buffer = new ReorderBuffer<Result>();
            buffer.put(0, new Result(0));
            if (Environment.get_variable("REORDER_CASE") == "taken")
                buffer.take();
            if (Environment.get_variable("REORDER_CASE") == "after-last")
                buffer.close(1);
            buffer.put(Environment.get_variable("REORDER_CASE") == "after-last" ? 1 : 0, new Result(0));

            return;
        }
        Environment.set_variable("REORDER_CASE", name, true);
        Test.trap_subprocess(null, 0, TestSubprocessFlags.DEFAULT);
        Test.trap_assert_failed();
    }
}

void many_threads_put_in_any_order_and_the_consumer_sees_them_in_order() throws Error {
    // the numbers are handed out in order, and none is handed out while it is too far ahead, as the
    // dispatcher of the import does it
    var buffer = new ReorderBuffer<Result>();
    var next_number = new int64[1];
    var mutex = Mutex();

    var producers = new Thread<bool>[PRODUCERS];
    for (int p = 0; p < PRODUCERS; p++) {
        producers[p] = new Thread<bool>("producer", () => {
            for (;;) {
                mutex.lock();
                int64 sequence = next_number[0]++;
                mutex.unlock();

                if (sequence >= TOTAL)
                    break;

                buffer.wait_for_room(sequence, PRODUCERS * 2);
                // some of the work takes longer than the work that follows it
                if ((sequence % 7) == 0)
                    Thread.usleep(300);

                buffer.put(sequence, new Result(sequence));
            }

            return true;
        });
    }

    int64 count = 0;
    int64 last = -1;
    bool in_order = true;
    var consumer = new Thread<bool>("consumer", () => {
        for (;;) {
            Result? result = buffer.take();
            if (result == null)
                break;

            if (result.sequence != last + 1)
                in_order = false;
            last = result.sequence;
            count++;
        }

        return true;
    });

    foreach (Thread<bool> producer in producers)
        assert(producer.join());
    buffer.close(TOTAL);
    assert(consumer.join());

    assert(in_order);
    assert(count == TOTAL);
}

int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/in-order", () => { try { results_that_arrive_in_order_come_out_in_order(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/out-of-order", () => { try { results_that_arrive_out_of_order_come_out_in_order(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/take-waits", () => { try { take_waits_for_the_next_number(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/take-until", () => { try { take_until_gives_up_at_the_deadline_and_takes_what_arrives_before_it(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/close-wakes", () => { try { close_wakes_a_consumer_that_waits_for_nothing(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/wait-for-room", () => { try { wait_for_room_holds_back_the_numbers_that_are_too_far_ahead(); } catch (Error e) { assert_not_reached(); } });
    Test.add_func("/refused", a_number_that_arrives_twice_or_late_stops_the_process);
    Test.add_func("/many-threads", () => { try { many_threads_put_in_any_order_and_the_consumer_sees_them_in_order(); } catch (Error e) { assert_not_reached(); } });

    return Test.run();
}
