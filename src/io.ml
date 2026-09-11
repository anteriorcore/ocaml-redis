(** Simpler interface to satisfy if you have the primitives *)
module type Unix_IO = sig
  include S.Base_IO

  val getaddrinfo : string -> string -> Unix.getaddrinfo_option list -> Unix.addr_info list t
  val connect : Unix.socket_domain -> Unix.sockaddr -> fd t

  val in_channel_of_descr : fd -> in_channel
  val out_channel_of_descr : fd -> out_channel

  val close : fd -> unit t
  val sleep : float -> unit t
end

module From_unix(UIO : Unix_IO with type io = unit) = struct
  include UIO

  let connect () host port =
    (if port == 0 then
       UIO.return (Unix.PF_UNIX, Unix.ADDR_UNIX host)
     else
       let port = string_of_int port in
       let addr_info =
         UIO.getaddrinfo host port [AI_FAMILY PF_INET] >>= function
         | ai::_ -> UIO.return ai
         | [] ->
           UIO.getaddrinfo host port [AI_FAMILY PF_INET6] >>= function
           | ai::_ -> UIO.return ai
           | [] -> UIO.fail (Failure "Could not resolve redis host!")
       in
       addr_info >|= fun {ai_family; ai_addr; _} -> (ai_family, ai_addr))
    >>= fun (ai_family, ai_addr) ->
    UIO.connect ai_family ai_addr >>= fun fd ->
    UIO.return
      { fd;
        in_ch = UIO.in_channel_of_descr fd;
        out_ch = UIO.out_channel_of_descr fd;
      }

  let sleep _ = UIO.sleep

  let fd2io _ = ()
end
