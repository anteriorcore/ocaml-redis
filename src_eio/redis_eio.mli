(**
   Eio client for Redis
*)

type eio_io = {
    clock : float Eio.Time.clock_ty Eio.Time.clock ;
    net : [ `Generic ] Eio.Net.ty Eio.Net.t ;
    sw : Eio.Switch.t ;
  }

val create_io : sw:Eio.Switch.t -> [> `Generic ] Eio.Net.ty Eio.Net.t -> float Eio.Time.clock_ty Eio.Time.clock  -> eio_io

module IO : Redis.S.IO
       with type 'a t = 'a
        and type 'a stream = 'a Seq.t
        and type io = eio_io

module Client : Redis.S.Client with module IO = IO

module Cache (Params : Redis.S.Cache_params) : Redis.S.Cache
  with module IO = IO
  with module Client = Client
  with module Params = Params

module Mutex : Redis.S.Mutex
  with module IO = IO
  with module Client = Client

module ClusterClient : Redis.S.Client with module IO = IO

module ClusterCache (Params : Redis.S.Cache_params) : Redis.S.Cache
  with module IO = IO
  with module Client = ClusterClient

module ClusterMutex : Redis.S.Mutex
  with module IO = IO
  with module Client = ClusterClient

module Pool : Redis.S.POOL
  with module IO = IO
   and module Client = Client
