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
      Eio.Fiber.first
        (fun () -> R.Pool.with_connection pool (fun _ ->
             Eio.Promise.resolve notify ();
             Eio.Fiber.await_cancel ()))
        (fun () -> Eio.Promise.await entered);
      assert_bool "pool can lend a connection after cancellation"
        (R.Pool.with_connection pool R.Client.ping)
    in
    let suite = "eio" >::: [
      Client.suite "simple";
      Cluster.suite "cluster";
      "binary pipeline" >:: Client.bracket pipeline;
      "cancelled pool checkout" >:: pool_cancellation;
    ] in
    let code = ref 0 in
    OUnit2.run_test_tt_main ~exit:(fun i -> code := i) suite;
    Client.teardown ();
    !code
  in
  exit code
