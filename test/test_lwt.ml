module Utils = struct
  module IO = Redis_lwt.Client.IO
  let spawn f ~on_complete =
    Lwt.async (fun () ->
        let open Lwt.Infix in
        let fut = f() in
        fut >|= fun x -> on_complete x)
end
module Test_lwt = Test.Make(Redis_lwt.Client)(Utils)
module Test_lwt_cluster = Test.Make(Redis_lwt.ClusterClient)(Utils)

open OUnit2
open Lwt.Infix

(* Compute fibonacci function using Redis as a memoization cache *)
module Test_lwt_fib = struct
  module C = Redis_lwt.Client
  module P = Redis_lwt.Pool
  module Cache = Redis_lwt.Cache(struct
      type key = int
      type data = int
      let cache_key i = Printf.sprintf "test_fib_%d" i
      let cache_expiration = Some 500
      let data_of_string = int_of_string
      let string_of_data = string_of_int
    end)

  let fib_ref n =
    let prev = ref 1 in
    let cur = ref 1 in
    for _i = 2 to n do
      let n = !cur in
      cur := !cur + !prev;
      prev := n
    done;
    !cur

  let check_fib n (pool:P.t) =
    let rec fib n =
      if n <= 1 then
        Lwt.return 1
      else (
        P.with_connection pool (fun c -> Cache.get c n) >>= function
        | Some n -> Lwt.return n
        | None ->
          let n1 = fib (n-1) in
          let n2 = fib (n-2) in
          n1 >>= fun n1 ->
          n2 >>= fun n2 ->
          let res = n1 + n2 in
          P.with_connection pool (fun c -> Cache.set c n res) >|= fun _ -> res
      )
    in
    let start = Unix.gettimeofday () in
    fib n >>= fun res ->
    let stop = Unix.gettimeofday () in
    let ref = fib_ref n in
    Printf.eprintf "fib %d = %d (expected: %d) in %.3fs\n" n res ref (stop -. start);
    OUnit.assert_equal ~printer:string_of_int ref res;
    Lwt.return ()

  let bracket test_case _ctx =
    try
      Lwt_main.run @@ P.with_pool ~size:32 Test_lwt.redis_spec_no_auth test_case
    with C.Unexpected reply as exn ->
      Printf.eprintf "Got unexpected reply: %s\n" (C.string_of_reply reply);
      raise exn

    let test_fib n = bracket (check_fib n)

    let suite =
      "fib" >::: [
        "10" >:: test_fib 10;
        "20" >:: test_fib 20;
        "30" >:: test_fib 30;
        "40" >:: test_fib 40;
        "60" >:: test_fib 60;
      ]

   let teardown =
     Test_lwt.bracket
       (fun conn ->
         C.keys conn "test_fib_*" >>= fun keys ->
         if keys <> [] then C.del conn keys >>= fun _ -> Lwt.return ()
         else Lwt.return ())
end

let test_pool_reconnect ctxt =
  let module C = Redis_lwt.Client in
  let module P = Redis_lwt.Pool in
  let exception Borrower_failed in
  let socket = Test.redis_test_socket () in
  let target =
    if Filename.is_relative socket then Filename.concat (Sys.getcwd ()) socket
    else socket
  in
  let alias = Filename.concat (bracket_tmpdir ctxt) "redis.sock" in
  let restore () = Unix.symlink target alias in
  restore ();
  let spec = C.connection_spec_unix_socket alias in
  Lwt_main.run @@ P.with_pool ~size:1 spec @@ fun pool ->
  Lwt.try_bind
    (fun () -> P.with_connection pool (fun _ ->
         Unix.unlink alias;
         Lwt.fail Borrower_failed))
    (fun () -> assert_failure "expected borrower to fail")
    Lwt.return >>= fun borrower_error ->
  restore ();
  C.with_connection spec C.ping >>= fun fresh ->
  assert_bool "fresh connection can ping after recovery" fresh;
  assert_equal 1 (P.size pool);
  Lwt_unix.with_timeout 2. (fun () -> P.with_connection pool C.ping) >|= fun pooled ->
  assert_bool "same pool can ping after recovery" pooled;
  assert_equal ~printer:Printexc.to_string Borrower_failed borrower_error

let suite =
  "lwt" >::: [
    Test_lwt.suite "simple";
    Test_lwt_cluster.suite "cluster";
    Test_lwt_fib.suite;
    "pool reconnect after outage" >:: test_pool_reconnect;
  ]

let () =
  Random.self_init ();
  let code = ref 0 in
  OUnit2.run_test_tt_main ~exit:(fun i->code := i) suite;
  Test_lwt.teardown ();
  Test_lwt_fib.teardown();
  exit @@ !code
