# dstr
Because cut is hard.

## Download

[Releases](https://github.com/hjalmare/dstr/releases)

## Usage
dstr reads lines of input from system in, splits it and then binds it onto symbols that can be printed or sent to another executable. 
It has features from cut, awk and xargs but with a more c-like interface.

```
dstr "destructoring output" executable?
```

Input lines are limited to 4 MiB. A longer line is skipped with a warning, and
the rest of the input is still processed.

### Destructoring
dstr splits input from system in, and uses a destructoring expression to bind
parts of the split input to a symbol name. 

There are two kinds of destructoring in dstr, _template destructoring_ which can be used on most text 
and _positional destructoring_ which can be used on space separated columns (and other csv formats in the future).

#### Template destructoring
Lets say you have a bunch of access logs that look like the following 

```
2022-05-04T11:13:39.686Z info: Received a GET request for /mypage
2022-05-04T11:13:40.286Z warn: Received a POST request for /mypage
``` 

and you want to rewrite it to another format. To do that you need to extract the different parts 
and then put them back in a different order.
Using template destructuring (written inside single quotes `' '`) you can replace the parts you want to extract
with `{symbol}` and the varying parts you do not care about with `{_}`.


```
$ cat log.log | dstr "'{ts} {_}: Received a {m} request for {url}' '{m} request for {url} at {ts}'"  
> GET request for /mypage at 2022-05-04T11:13:39.686Z
> POST request for /mypage at 2022-05-04T11:13:40.286Z
```

#### Positional destructoring
You have been given a db dump of a users table with the folowing space separated columns: 
id, email, age, pokemons, contact. 
And you need to extract the email and contact fields to feed into some other script. 
Positional destructoring is intended for this usecase and are written inside square brackets `[ ]`. 

```
$ cat dump.csv
> 543345 asdf@asdf.com 43 2 true
> 543346 qwerty@asdf.com 1 1 false
> 543347 foo@bar.com 38 19 true

$ cat dump.csv | dstr "[_ em ... c] em c"
> asdf@asdf.com true
> qwerty@asdf.com false
> foo@bar.com true
```


`[a b]` &ensp; binds the first and second parts of the input to `a` and `b`.

Underscore `_` can be used to skip input.

`[_ b]` &ensp; binds only the second part of the input to `b`.


Inserting a ellipsis `...` into the expression will tell dstr to skip to the end of the input.

`[a ... z]` &ensp; binds the first and last parts of the input to `a` and `z`.

`[a ... y _]` &ensp; binds the first and the second last parts of the input to `a` and `y`.

### Output
The output consists of a list of symbols and strings.

`[a b] b a` &ensp; Outputs the value of `b` then the value of `a`

To output a string use single quotes `'`

`[a] 'Look: ' a` &ensp; Outputs the string `"Look:"` then the value of `a`

dstr supports string interpolation with `{symbol}`

`[a] 'Look: {a}'` &ensp; will replace `{a}` with the value of the symbol `a`. If `a` has the value `here` it will output `Look: here`


### Built in functions
Functions can either be invoked using c-like syntax where arguments are separated by a space `first(val 3)`.
Or dot syntax can be used like this: `val.first(3)` here val is inserted as the first argument to `first`.

There is currently a small selection of functions implemented.

| Function                | Dot syntax              | Description                                                                           |
|-------------------------|-------------------------|---------------------------------------------------------------------------------------|
| `first(val num)`        | `val.first(num)`        | Takes the first `num` characters from `val`                                           |
| `slice(val start len?)` | `val.slice(start len?)` | Takes `len` characters from `val` starting at `start`; a negative `start` counts from the end |
| `index(val needle)`     | `val.index(needle)`     | Returns the index of `needle` in `val`, or `-1`                                       |
| `rpad(val num)`         | `val.rpad(num)`         | Pads the right side of `val` with spaces so that it is `num` characters long          |
| `rpad(val num ptrn)`    | `val.rpad(num ptrn)`    | Pads the right side of `val` with `ptrn` so that it is `num` characters long          |
| `lpad(val num)`         | `val.lpad(num)`         | Pads the left side of `val` with spaces so that it is `num` characters long           |
| `lpad(val num ptrn)`    | `val.lpad(num ptrn)`    | Pads the left side of `val` with `ptrn` so that it is `num` characters long           |
| `upper(val)`            | `val.upper()`           | Return the upper case version of `val`                                                |
| `lower(val)`            | `val.lower()`           | Return the lower case version of `val`                                                |
| `replace(val s r)`      | `val.replace(s r)`      | Replace all instances of the string `s` with `r` within `val`                         |
| `repeat(val n)`         | `val.repeat(n)`         | Returns `val` repeated `n` times                                                      |
| `trim(val)`             | `val.trim()`            | Remove all whitespace from both ends of var                                           |
| `trim(val prtn)`        | `val.trim(ptrn)`        | Remove all characters in `ptrn` from both ends of var                                 |
| `length(val1)`          | `val1.length()`         | Returns the length of the string `val1`                                               |
| `env(name default?)`    | `name.env(default?)`    | Returns the environment variable `name`, or `default` when it is missing              |
| `readFile(path)`        | `path.readFile()`       | Returns the contents of the file at `path` (cached, 64 MiB limit)                     |
| `eq(val1 val2)`         | `val1.eq(val2)`         | Returns true if `val1 = val2`                                                         |
| `startsWith(val1 val2)` | `val1.startsWith(val2)` | Returns true if `val1` starts with the value of `val2`                                |
| `endsWith(val1 val2)`   | `val1.endsWith(val2)`   | Returns true if `val1` ends with the value of  `val2`                                 |
| `contains(val1 val2)`   | `val1.contains(val2)`   | Returns true if `val1` contains the value of  `val2`                                  |
| `gt(val1 val2)`         | `val1.gt(val2)`         | Returns true if `val1` is greater than `val2`                                         |
| `lt(val1 val2)`         | `val1.lt(val2)`         | Returns true if `val1` is less than `val2`                                            |
| `not(val1)`             | `val1.not()`            | Inverts the boolean value of `val1`                                                   |
| `and(val1 val2)`        | `val1.and(val2)`        | Boolean and, returns true if all arguments are true. Can take any number of arguments |
| `or(val1 val2)`         | `val1.or(val2)`         | Boolean or, returns true if any argument is true. Can take any number of arguments    |
| `if(pred tr fa)`        | `pred.if(tr fa)`        | If `pred` is true returns `tr` else `fa`  Example: `if(a.eq(b) 'same' 'not same')`    |
| `cmd(command args..)`   | `command.cmd(args..)`   | Execute `command` with a optional list of args Example: `cmd('echo' '-n' a)`          |
| `pipe(val cmd args..)`  | `val.pipe(cmd args..)`  | Execute `cmd` and pipe `val` out to `cmd` Example: `a.pipe('sed' 's/A/a/')`           |
| `max(val1 val2...)`     | `val1.max(val2...)`     | Returns the largest of the arguments                                                  |
| `min(val1 val2...)`     | `val1.min(val2...)`     | Returns the smallest of the arguments                                                 |
| `sum(val...)`           | `val.sum()`             | Returns the sum of the arguments                                                      |


### Filtering 

dstr can filter input based on a filter function. In the csv example above we could use a filter function to filter out the items where contact is `false`.

```
$ cat dump.csv
> 543345 asdf@asdf.com 43 2 true
> 543346 qwerty@asdf.com 1 1 false
> 543347 foo@bar.com 38 19 true

$ cat dump.csv | dstr "[_ em ... c].filter(eq(c 'true')) em"
> asdf@asdf.com
> foo@bar.com 
```

#### Available filter functions

These are the currently implemented filter functions.

| Filter         | Description                                 |
|----------------|---------------------------------------------|
| `first(num)`   | Process only the first `num` items of input |
| `tail(num)`    | Process only the last `num` items of input  |
| `skip(num)`    | Skip the first `num` items of input         |
| `filter(pred)` | Only process input that matches pred        |
| `uniq(key?)`   | Drop adjacent duplicate items               |
| `takeWhile(pred)` | Process while `pred` is true             |
| `dropWhile(pred)` | Skip while `pred` is true                |
| `number()`     | Prepend a 1-based line number named `number` |
| `join(sep)`    | Join all input fields into one field named `joined` |


## A contrived example
Lets construct a command that prints the names of all markdown files in a directory followed by the md5 sum of its filename, and the md5 of the file.


We can start by listing the files 

```
$ ls -ld *
> -rw-rw-r-- 1 hjalle hjalle  822 okt 27 17:39 ABOUT.md
> -rwxrwxr-x 1 hjalle hjalle  148 okt 16 08:26 build_pak.sh
> -rw-rw-r-- 1 hjalle hjalle  922 maj 30  2023 build.zig
> -rw-rw-r-- 1 hjalle hjalle 1073 dec  8  2022 LICENSE
> -rw-rw-r-- 1 hjalle hjalle 8548 dec 19 16:48 README.md
> drwxrwxr-x 2 hjalle hjalle 4096 sep 28 12:25 releases
> -rwxrwxr-x 1 hjalle hjalle  291 feb 12  2023 rel_tag.sh
> drwxrwxr-x 2 hjalle hjalle 4096 dec 13 17:55 src
> drwxr-xr-x 6 hjalle hjalle 4096 jan  3  2023 zig-cache
> drwxr-xr-x 3 hjalle hjalle 4096 sep 28 12:26 zig-out
```

We can use dstr to extract the last column and then a filter expression filter out things that do not have the `.md` suffix.

And yes we could use `ls -d1 *` to only list the filenames, but that's not educational.

```
ls -ld * | dstr "[... a].filter(a.endsWith('.md')) a"
> ABOUT.md
> README.md
```

Now we want the md5 of the filename, we can get that by piping the filename through the `md5sum` program

```
ls -ld * | dstr "[... a].filter(a.endsWith('.md')) a a.pipe('md5sum')"
> ABOUT.md 04b245524e2e996e7a38bbfdf3de29f8 -
> README.md 04c6e90faac2675aa89e2176d2eec7d8 -
```

`md5sum` outputs a annoying dash at the end, we can pipe it through `dstr` to pick out the first column.

```
ls -ld * | dstr "[... a].filter(a.endsWith('.md')) a a.pipe('md5sum').pipe('dstr' '[a] a')"
> ABOUT.md 04b245524e2e996e7a38bbfdf3de29f8
> README.md 04c6e90faac2675aa89e2176d2eec7d8
```

Thats better, now we can get the md5 of the file itself, this is done by invoking `md5sum` with the filename as an argument. Yet again we pipe it through `dstr` to only get the md5 value

```
ls -ld * | dstr "[... a].filter(a.endsWith('.md')) a a.pipe('md5sum').pipe('dstr' '[a] a') cmd('md5sum' a).pipe('dstr' '[a] a')" 
> ABOUT.md 04b245524e2e996e7a38bbfdf3de29f8 5d22bb958d6896cff8cc4e2032bbe57e
> README.md 04c6e90faac2675aa89e2176d2eec7d8 35156376b5a04f2c90c903ebf282dfe5
```

## More examples

A little bit of everything
```
$ ls -ld * | dstr "[... f] if(f.endsWith('.sh') 'Shell: {f}' 'File: {f}').upper()"
> SHELL: BUILD_PAK.SH
> FILE: BUILD.ZIG
> FILE: LICENSE
> FILE: README.MD
> SHELL: REL_TAG.SH
> FILE: SRC
> FILE: ZIG-CACHE
> FILE: ZIG-OUT
```

Print the second last item
```
$ echo AA BB CC DD | dstr "[... c _] c"
> CC
```

Use string interpolation to join inputs
```
$ echo AA BB CC DD | dstr "[a ... d] '{a}_{d}'"
> AA_DD
```

Extract filename and size from ls
```
$ ls -ld * | dstr "[_ _ _ _ si ... fi] fi 'size:' si"
> build.zig size: 481
> LICENSE size: 1073
> README.md size: 217
> src size: 4096
> zig-cache size: 4096
> zig-out size: 4096
```

Send output to another executable
```
$ cat test.sh 
> #!/bin/bash
> echo  "Invoked:" $1 $2

$ ls -ld * | dstr "[_ _ _ _ si ... fi] fi 'size: {si}'" ./test.sh
> Invoked: build.zig size: 481
> Invoked: LICENSE size: 1073
> Invoked: README.md size: 1918
> Invoked: src size: 4096
> Invoked: test.sh size: 37
> Invoked: zig-cache size: 4096
> Invoked: zig-out size: 4096
```


## Examples by feature

### String functions

Take a date apart with `slice`. A negative start counts from the end.

```
$ echo 2022-05-04 | dstr "[d] d.slice(0 4) d.slice(5 2) d.slice(-2)"
> 2022 05 04
```

Find a substring with `index`. It returns `-1` when the needle is missing.

```
$ echo 'GET /mypage' | dstr "[m u] if(u.index('mypage').gt(-1) 'page' 'other')"
> page
```

Repeat a string with `repeat`, and add numbers with `sum`.

```
$ echo x | dstr "[a] a.repeat(3)"
> xxx

$ echo '2 3 5' | dstr "[a b c] sum(a b c)"
> 10
```

Read an environment variable with `env`, with a fallback when it is missing.

```
$ echo hi | DSTR_NAME=world dstr "[a] str('hello ' env('DSTR_NAME'))"
> hello world

$ echo hi | dstr "[a] env('DSTR_MISSING' 'anonymous')"
> anonymous
```

Read a file with `readFile`. The contents are cached, so a large pipeline reads the file once.

```
$ echo . | dstr "[a] readFile('src/VERSION.txt').trim()"
> SNAPSHOT
```

### Stream steps

Keep the last lines with `tail`.

```
$ printf '1\n2\n3\n4\n5\n' | dstr "[a].tail(2) a"
> 4
> 5
```

Drop adjacent duplicates with `uniq`. Combine it with `sort` to drop all duplicates.

```
$ printf 'a\na\nb\nb\na\n' | dstr "[a].uniq() a"
> a
> b
> a

$ printf 'b\na\nb\n' | dstr "[a].sort(a).uniq() a"
> a
> b
```

`takeWhile` stops at the first line that fails the predicate; `dropWhile` skips until the first line that passes.

```
$ printf '1\n2\n3\n4\n5\n' | dstr "[a].takeWhile(a.lt('3')) a"
> 1
> 2

$ printf '1\n2\n3\n4\n5\n' | dstr "[a].dropWhile(a.lt('3')) a"
> 3
> 4
> 5
```

Add a line number with `number`, and join all lines with `join`.

```
$ printf 'alpha\nbeta\n' | dstr "[a].number() number a"
> 1 alpha
> 2 beta

$ printf 'a\nb\nc\n' | dstr "[a].join(',') joined"
> a,b,c
```

Stream steps compose. This filters, then numbers the remaining lines.

```
$ printf 'a\nb\nc\n' | dstr "[a].filter(a.eq('b')).number() number a"
> 1 b
```
