open OUnit2

let () =
  Random.self_init ();
  let code = Eio_main.run @@ fun env ->
    Eio.Switch.run @@ fun sw ->
    let module R = Redis_eio.Make(struct
        let sw = sw
        let net = Eio.Stdenv.net env
      end) in
    let module Utils = struct
      module IO = R.IO
      let spawn f ~on_complete = Eio.Fiber.fork ~sw (fun () -> on_complete (f ()))
    end in
    let module Client = Test.Make(R.Client)(Utils) in
    let module Cluster = Test.Make(R.ClusterClient)(Utils) in
    let pipeline conn =
      let value = String.init 100_000 (fun i -> Char.chr (i mod 256)) in
      let commands = [["ECHO"; value]; ["ECHO"; ""]; ["PING"]] in
      assert_equal [`Bulk (Some value); `Bulk (Some ""); `Status "PONG"]
        (R.Client.send_pipelined_custom_requests conn commands)
    in
    let pool_cancellation _ =
      Eio.Time.with_timeout_exn (Eio.Stdenv.clock env) 5. @@ fun () ->
      R.Pool.with_pool ~size:1 Client.redis_spec_no_auth @@ fun pool ->
      let entered, notify = Eio.Promise.create () in
      let waiting, cancel_borrower = Eio.Promise.create () in
      Eio.Fiber.both
        (fun () -> Eio.Fiber.first
             (fun () -> R.Pool.with_connection pool (fun _ ->
                  Eio.Promise.resolve notify ();
                  Eio.Fiber.await_cancel ()))
             (fun () -> Eio.Promise.await waiting))
        (fun () ->
           Eio.Promise.await entered;
           Eio.Promise.resolve cancel_borrower ();
           assert_bool "waiting checkout recovers after cancellation"
             (R.Pool.with_connection pool R.Client.ping))
    in
    let pool_reconnect _ =
      let exception Borrower_failed in
      let exception Connect_failed in
      let available = ref true in
      let closed = ref 0 in
      let module Flaky_client = struct
        include R.Client
        let connect spec = if !available then connect spec else raise Connect_failed
        let disconnect c = disconnect c; Stdlib.incr closed
      end in
      let module Pool = Redis.Pool.Make(R.IO)(Flaky_client) in
      let spec = Client.redis_spec_no_auth in
      Eio.Time.with_timeout_exn (Eio.Stdenv.clock env) 2. @@ fun () ->
      Pool.with_pool ~size:1 spec @@ fun pool ->
      let break_connection () =
        Pool.with_connection pool (fun _ ->
            available := false;
            raise Borrower_failed)
      in
      let first_error =
        match break_connection () with
        | () -> assert_failure "expected borrower to fail"
        | exception e -> e
      in
      available := true;
      assert_bool "fresh connection can ping" (R.Client.with_connection spec R.Client.ping);
      assert_equal 1 (Pool.size pool);
      assert_bool "same pool can ping after recovery" (Pool.with_connection pool R.Client.ping);
      assert_equal Borrower_failed first_error;
      assert_equal 1 !closed;
      assert_raises Borrower_failed break_connection;
      assert_raises Connect_failed (fun () -> Pool.with_connection pool R.Client.ping);
      available := true;
      assert_bool "checkout retries a failed connect" (Pool.with_connection pool R.Client.ping)
    in
    let suite = "eio" >::: [
      Client.suite "simple";
      Cluster.suite "cluster";
      "binary pipeline" >:: Client.bracket pipeline;
      "cancelled pool checkout" >:: pool_cancellation;
      "pool reconnect after outage" >:: pool_reconnect;
    ] in
    let code = ref 0 in
    OUnit2.run_test_tt_main ~exit:(fun i -> code := i) suite;
    Client.teardown ();
    !code
  in
  exit code
