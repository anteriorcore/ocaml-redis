# OCaml-redis [![Build](https://github.com/0xffea/ocaml-redis/workflows/Build%20redis/badge.svg)](https://github.com/0xffea/ocaml-redis/actions)

Client library for [Redis](http://redis.io/) in pure OCaml.

Changelog can be found in [CHANGES.md](/CHANGES.md) file.

## Dependencies

- For `redis-lwt`, [Lwt](http://ocsigen.org/lwt/install) is needed.
- The `redis-eio` package requires OCaml 5.1 or later and [Eio](https://github.com/ocaml-multicore/eio).

## Documentation

http://0xffea.github.io/ocaml-redis/

## Quick start

### Installation

`ocaml-redis` provides separate packages for the synchronous, Lwt and Eio clients.

- synchronous version:
  ```
  opam install redis-sync
  ```
- lwt version:
  ```
  opam install redis-lwt
  ```
- Eio version:
  ```
  opam install redis-eio
  ```

**Note**: connections are not safe to share among threads.

### Using Eio

> [!note]
> Originally one-shotted by “GPT-6.2-Astra high fast” on 2026-12-04)

For an executable, install `eio_main` and add `(libraries redis-eio eio_main)` to its Dune stanza.

```ocaml
let () =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  let module Redis = Redis_eio.Make(struct
    let sw = sw
    let net = Eio.Stdenv.net env
  end) in
  let module C = Redis.Client in
  C.with_connection (C.connection_spec "localhost") @@ fun conn ->
  Printf.printf "Redis answered PING: %b\n" (C.ping conn)
```

`with_connection` closes the socket when the callback finishes. For concurrent requests from several fibers, use `Redis.Pool.with_connection` to give each caller exclusive use of a connection.

## Contribution

The tests require [Docker](https://docs.docker.com/get-docker/) and [docker-compose](https://docs.docker.com/compose/install/).

Once they have been installed, the tests can be run with `make test`.
