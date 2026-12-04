(** Direct-style Redis client for Eio. *)

(** Connections opened by this client are attached to [sw]. *)
module Make (Config : sig
    val sw : Eio.Switch.t
    val net : Eio_unix.Net.t
  end) : sig
  module IO : Redis.S.IO with type 'a t = 'a and type 'a stream = 'a Stream.t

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
end
