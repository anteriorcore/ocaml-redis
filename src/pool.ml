

module Make(IO : S.IO)(Client : S.Client with module IO=IO)
  : S.POOL with module IO = IO and module Client = Client
= struct
  module IO = IO
  module Client = Client

  open IO

  type t = {
    mutex: IO.mutex;
    condition: IO.condition; (* for threads waiting for a connection *)
    pool: Client.connection Queue.t; (* connections available *)
    mutable vacant: int; (* available slots that need a new connection *)
    spec: Client.connection_spec;
    size: int;
    mutable closed: bool; (* once true, no query accepted *)
  }

  let size self = self.size

  (* initialize [i] connections *)
  let rec init_conns (self:t) i : unit IO.t =
    if i<=0 then IO.return ()
    else (
      Client.connect self.spec >>= fun c ->
      Queue.push c self.pool;
      init_conns self (i-1)
    )

  let create ~size spec : t IO.t =
    if size < 1 then invalid_arg "pool.create: size >= 1 required";
    let self = {
      mutex=IO.mutex_create ();
      condition=IO.condition_create();
      pool=Queue.create ();
      vacant=0;
      spec;
      size;
      closed = false;
    } in
    init_conns self size >>= fun () ->
    IO.return self

  let close (self:t) : unit IO.t =
    let rec drain () =
      if Queue.is_empty self.pool then IO.return ()
      else Client.disconnect (Queue.pop self.pool) >>= drain
    in
    IO.mutex_with self.mutex (fun () ->
        self.closed <- true;
        IO.condition_broadcast self.condition;
        drain ())

  let with_pool ~size spec f : _ IO.t =
    create ~size spec >>= fun pool ->
    IO.try_bind
      (fun () -> f pool)
      (fun x -> close pool >|= fun () -> x)
      (fun e -> close pool >>= fun () -> IO.fail e)

  let release_slot self conn =
    IO.mutex_with self.mutex (fun () ->
        if self.closed then (
          match conn with
          | Some c -> Client.disconnect c
          | None -> IO.return ()
        ) else (
          (match conn with
           | Some c -> Queue.push c self.pool
           | None -> self.vacant <- self.vacant + 1);
          IO.condition_signal self.condition;
          IO.return ()
        ))

  let acquire self =
    let rec take_slot () =
      if self.closed then IO.fail (Failure "pool closed")
      else if not (Queue.is_empty self.pool) then IO.return (Some (Queue.pop self.pool))
      else if self.vacant > 0 then (
        self.vacant <- self.vacant - 1;
        IO.return None
      ) else IO.condition_wait self.condition self.mutex >>= take_slot
    in
    IO.mutex_with self.mutex take_slot >>= function
    | Some c -> IO.return c
    | None ->
      IO.catch (fun () -> Client.connect self.spec)
        (fun e -> release_slot self None >>= fun () -> IO.fail e)

  let with_connection self f =
    acquire self >>= fun c ->
    IO.try_bind (fun () -> f c)
      (fun x -> release_slot self (Some c) >|= fun () -> x)
      (fun e ->
         (* A transfer may have been interrupted. Retire the socket and
            preserve the borrower's exception even if closing also fails. *)
         IO.catch (fun () -> Client.disconnect c) (fun _ -> IO.return ()) >>= fun () ->
         release_slot self None >>= fun () ->
         IO.fail e)

end
