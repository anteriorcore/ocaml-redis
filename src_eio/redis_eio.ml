module Condition = Eio.Condition

type eio_io = {
    clock : float Eio.Time.clock_ty Eio.Time.clock ;
    net : [ `Generic ] Eio.Net.ty Eio.Net.t ;
    sw : Eio.Switch.t ;
  }

module IO = struct
  type 'a t = 'a

  type 'a stream = 'a Seq.t
  type stream_count = unit

  type write_op =
    | Close
    | Flush
    | Write of string

  type in_channel = Eio.Buf_read.t
  type out_channel = write_op Eio.Stream.t
  type close_flow = [ Eio.Flow.two_way_ty | Eio.Resource.close_ty ] Eio.Flow.two_way
  type io = eio_io
  type fd = {
      flow : close_flow ;
      writer : write_op Eio.Stream.t ;
      io : io ;
    }

  type connection = {
      fd : fd ;
      in_ch : in_channel ;
      out_ch : out_channel ;
    }

  let (>>=) a f = f a
  let (>|=) a f = f a
  let catch f exn_handler = try f () with e -> exn_handler e
  let try_bind f bind_handler exn_handler = try f () >>= bind_handler with e -> exn_handler e
  let ignore_result = ignore
  let return a = a
  let fail e = raise e
  let run a = a
  let atomic f ch = (*NOCOMMIT: needs flow-reentrant mutex *) f ch

  let input_char = Eio.Buf_read.any_char
  let really_input (c : in_channel) (buf : bytes) (pos : int) (len : int) =
    let data = Eio.Buf_read.take len c in
    Bytes.blit_string data 0 buf pos len

  let close = function
    | { flow; writer } ->
       Eio.Stream.add writer Close;
       Eio.Flow.close flow

  let output_string writer s = Eio.Stream.add writer (Write s)
  let flush writer = Eio.Stream.add writer Flush

  let iter = List.iter
  let iter_serial = List.iter
  let map = List.map
  let map_serial = List.map
  let fold_left = List.fold_left

  let stream_from = Seq.of_dispenser
  let stream_next s = s |> Seq.uncons |> Option.get |> fst

  type mutex = Eio.Mutex.t
  let mutex_create = Eio.Mutex.create
  let mutex_with m f = Eio.Mutex.use_rw ~protect:false m f

  type condition = Condition.t
  let condition_create = Condition.create
  let condition_wait = Condition.await
  let condition_signal = Condition.broadcast (* no Eio.Condition.signal.  Is this safe? *)
  let condition_broadcast = Condition.broadcast

  let spec2conn net host port : Eio.Net.Sockaddr.stream =
    if port == 0
    then `Unix host
    else
      (* Eio guarantees a non-empty list *)
      Eio.Net.getaddrinfo_stream net ~service:(Int.to_string port) host |> List.hd

  let fork_writer ~sw flow : write_op Eio.Stream.t =
    let stream = Eio.Stream.create 0 in
    Eio.Fiber.fork ~sw (fun () ->
      Eio.Buf_write.with_flow flow (fun w ->
          while begin
            match Eio.Stream.take stream with
            | Close -> false
            | Flush -> Eio.Buf_write.flush w; true
            | Write s -> Eio.Buf_write.string w s; true
            end do ()
          done));
    stream

  let connect io host port : connection =
    let { clock ; net ; sw } = io in
    let flow = Eio.Net.connect ~sw net (spec2conn net host port) in
    let writer = fork_writer ~sw flow in
    {
      fd = {
        flow = (flow :> close_flow ) ;
        writer ;
        io ;
      };
      (* Buffer sizes chosen at random *)
      in_ch = Eio.Buf_read.of_flow ~max_size:10000000 ~initial_size:15000 flow ;
      out_ch = writer ;
    }

  let fd2io conn = conn.io

  let sleep io = Eio.Time.sleep io.clock
end

let create_io ~sw net clock = { sw ; net = (net :> [ `Generic ] Eio.Net.ty Eio.Net.t) ; clock ; }


module Client = Redis.Client.Make(IO)
module Cache = Redis.Cache.Make(IO)(Client)
module Mutex = Redis.Mutex.Make(IO)(Client)

module ClusterClient = Redis.Client.MakeCluster(IO)
module ClusterCache = Redis.Cache.Make(IO)(ClusterClient)
module ClusterMutex = Redis.Mutex.Make(IO)(ClusterClient)

module Pool = Redis.Pool.Make(IO)(Client)
