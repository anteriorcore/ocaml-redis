module Make (Config : sig
    val sw : Eio.Switch.t
    val net : Eio_unix.Net.t
  end) = struct
  module IO = struct
    type 'a t = 'a
    type fd = Eio_unix.Net.stream_socket_ty Eio.Resource.t
    type in_channel = {
      reader : Eio.Buf_read.t;
      lock : Eio.Mutex.t option;
    }
    type out_channel = fd * Eio.Buf_write.t
    type 'a stream = 'a Stream.t
    type stream_count = int

    let (>>=) x f = f x
    let (>|=) x f = f x
    let return x = x
    let run x = x
    let fail = raise
    let ignore_result = ignore
    let try_bind f ok error =
      match f () with
      | x -> ok x
      (* Pool cleanup can need I/O after a borrower has been cancelled. *)
      | exception e -> Eio.Cancel.protect (fun () -> error e)
    let catch f error = try_bind f Fun.id error

    let getaddrinfo host port options =
      Eio_unix.run_in_systhread (fun () -> Unix.getaddrinfo host port options)
    let connect _family addr =
      Eio.Net.connect ~sw:Config.sw Config.net (Eio_unix.Net.sockaddr_of_unix_stream addr)
    let close = Eio.Flow.close
    let sleep = Eio_unix.sleep

    let in_channel_of_descr fd =
      { reader = Eio.Buf_read.of_flow fd ~max_size:4096; lock = Some (Eio.Mutex.create ()) }

    let atomic f ch =
      match ch.lock with
      | None -> f ch
      | Some lock ->
        (* Nested replies are parsed through the already locked channel. *)
        Eio.Mutex.use_ro lock (fun () -> f { ch with lock = None })

    let input_char ch = Eio.Buf_read.any_char ch.reader
    let really_input ch dst off len =
      if off < 0 || len < 0 || off > Bytes.length dst - len then
        invalid_arg "really_input";
      let rec copy off len =
        if len > 0 then (
          Eio.Buf_read.ensure ch.reader 1;
          let buf = Eio.Buf_read.peek ch.reader in
          let n = min len (Cstruct.length buf) in
          Cstruct.blit_to_bytes buf 0 dst off n;
          Eio.Buf_read.consume ch.reader n;
          copy (off + n) (len - n)
        )
      in
      copy off len

    let out_channel_of_descr fd = fd, Eio.Buf_write.create 4096
    let output_string (_, writer) s = Eio.Buf_write.string writer s
    let flush (fd, writer) =
      let len = Eio.Buf_write.pending_bytes writer in
      if len > 0 then (
        Eio.Flow.write fd (Eio.Buf_write.await_batch writer);
        Eio.Buf_write.shift writer len
      )

    let iter f xs = Eio.Fiber.List.iter f xs
    let map f xs = Eio.Fiber.List.map f xs
    let iter_serial = List.iter
    let map_serial = List.map
    let fold_left = List.fold_left
    let stream_from = Stream.from
    let stream_next = Stream.next

    type mutex = Eio.Mutex.t
    let mutex_create = Eio.Mutex.create
    let mutex_with = Eio.Mutex.use_ro
    type condition = Eio.Condition.t
    let condition_create = Eio.Condition.create
    let condition_wait = Eio.Condition.await
    let condition_signal = Eio.Condition.broadcast
    let condition_broadcast = Eio.Condition.broadcast
  end

  module Client = Redis.Client.Make(IO)
  module Cache = Redis.Cache.Make(IO)(Client)
  module Mutex = Redis.Mutex.Make(IO)(Client)

  module ClusterClient = Redis.Client.MakeCluster(IO)
  module ClusterCache = Redis.Cache.Make(IO)(ClusterClient)
  module ClusterMutex = Redis.Mutex.Make(IO)(ClusterClient)

  module Pool = Redis.Pool.Make(IO)(Client)
end
