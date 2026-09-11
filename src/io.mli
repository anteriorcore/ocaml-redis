module type Unix_IO = sig
  include S.Base_IO

  val getaddrinfo : string -> string -> Unix.getaddrinfo_option list -> Unix.addr_info list t
  val connect : Unix.socket_domain -> Unix.sockaddr -> fd t

  val in_channel_of_descr : fd -> in_channel
  val out_channel_of_descr : fd -> out_channel

  val close : fd -> unit t
  val sleep : float -> unit t
end

module From_unix(IO : Unix_IO with type io = unit) : S.IO
