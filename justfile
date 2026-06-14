image := "rem-asm"

docker-build:
    docker build -t {{image}} .

build: docker-build
    docker run --rm -v "$PWD:/build" {{image}} bash -c "as --64 -o rem.o rem.s && ld -o rem rem.o"

clean:
    rm -f rem rem.o

test: build
    docker run --rm -v "$PWD:/build" {{image}} bash test.sh

run *args: build
    docker run --rm -v "$PWD:/build" {{image}} ./rem {{args}}
