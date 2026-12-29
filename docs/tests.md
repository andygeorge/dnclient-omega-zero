# Tests

```sh
sh test/run.sh            # all, about two minutes
sh test/run.sh enrolls    # one
```

You need podman (or set `ENGINE=docker`) and a computer whose kernel has TUN.

The tests run `boot.sh` in a container with the BusyBox that BaseOS has. `dnclient` and the server are fakes, in `test/fake/`: no enrollment code is used and nothing is enrolled.

The cases are in `test/cases.sh`.
