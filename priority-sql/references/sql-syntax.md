## 2. Supported syntax worth knowing

### Ternary expression
```sql
(condition ? value_if_true : value_if_false)
```
This is Priority's equivalent of `CASE WHEN ... THEN ... ELSE ... END` or `IIF(...)`.
- Conditions use `=`, `<>`, `AND`, `OR` keywords.
- Can be nested: `(A = 'Y' ? 'X' : (B = 'Y' ? 'Y' : 'Z'))`
- Works in SELECT lists, WHERE clauses, and variable assignments.
- Does **not** use `||` or `&&` for boolean operators — use `AND` / `OR`.

### `STRCAT(arg1, arg2, ...)` — string concatenation
```sql
:DOCNO = STRCAT(:PREFIX, ITOA(:NUM, :WIDTH));
```

### `ITOA(int)` / `ITOA(int, width)` — integer to string
```sql
KEY1 = ITOA(:PART_ID)           /* no padding */
KEY1 = ITOA(:NUM, 6)            /* zero-padded to width 6 */
```
Required when storing an integer value into a string column (e.g. KEY1/KEY2 in GENERALLOAD).

### `DTOA(date, format)` — date to string
```sql
:YEAR = DTOA(0 + :DATE, 'YY');
```

### `STRLEN(str)`, `SUBSTR(str, start, len)`, `STRINDEX(full, search, index)`
Standard string functions available in Priority.

### The `DUMMY` table

`DUMMY` is a special single-record, single-column table used whenever a
`SELECT` is needed to evaluate an expression or assign a variable
without reading from a real table. Unlike querying even a small real
table, `SELECT ... FROM DUMMY` does not access the table at all — the
engine short-circuits it entirely, making it the fastest possible source
for expression evaluation.

```sql
/* Assign a computed value to a variable */
SELECT SQL.TMPFILE INTO :TMP FROM DUMMY;
SELECT STRCAT(:PREFIX, '_', :SUFFIX) INTO :FULLNAME FROM DUMMY;
/* ENTMESSAGE must always run against DUMMY */
SELECT ENTMESSAGE('$', 'P', 10) INTO :MSG FROM DUMMY;
/* equivalent explicit form: */
SELECT ENTMESSAGE('$', 'P', 10) INTO :MSG FROM DUMMY;
```

Always use `DUMMY` (rather than a real table) when the query result
depends only on variables or scalar functions — it is both semantically
clearer and faster.

Ref: [SQL Variables — The DUMMY Table](https://prioritysoftware.github.io/sdk/SQL-Variables#the-dummy-table)

### `LIKE` — extended patterns, the single-line rule, and no variables

Priority extends standard `LIKE` wildcards and adds constraints not
present in standard SQL.

**Hard rule — the pattern must be a constant string; it cannot embed
a variable.**
```sql
/* WRONG — variable interpolated inside the LIKE pattern */
SELECT FLD_A FROM TBL WHERE FLD_B LIKE '%:varname%';
```
A colon-prefixed name inside single quotes is not substituted — quotes
suppress variable expansion — so this either fails outright or silently
matches the literal text `:varname` instead of the variable's value.
There is no way to parameterize a `LIKE` pattern with a runtime value.
**Pattern to replace it:** for a "contains" check against a runtime
value, use `STRINDEX(:FIELD, :SUBSTR, 1) > 0` (or `SUBSTR`/`STRLEN`
comparisons for prefix/suffix checks) instead of `LIKE`.
```sql
/* CORRECT — runtime substring check without LIKE */
SELECT FLD_A FROM TBL WHERE STRINDEX(FLD_B, :SUBSTR, 1) > 0;
```

**Wildcards:**
- `_` — matches a single character
- `%` — matches any number of characters (including zero)

**Character brackets `|...|`** — enclose a set or range of characters
to match any one of them:
```sql
WHERE PARTNAME LIKE '|A-D|%'   /* starts with A, B, C, or D */
```

**Negation `\^`** inside brackets — match any character *other than*
those listed:
```sql
WHERE PARTNAME LIKE '|\^A-D|%'  /* does NOT start with A-D */
```

**Escaping a wildcard/bracket character** — prefix it with `\` to
match it literally:
```sql
WHERE PARTNAME LIKE 'A\%'   /* matches the literal string "A%" */
```

**Hard rule — a `LIKE` expression must stay on a single line.**
Unlike other WHERE clauses, which are normally broken across lines for
the 68-character limit (see the code style reference), a `LIKE '...'` clause itself must never
be split — don't let a line break fall between the column, `LIKE`, and
its pattern string.
```sql
/* WRONG — LIKE split across lines */
WHERE (PARTNAME LIKE '%' OR PART.PARTDES
LIKE '%' OR EPARTDES LIKE '%')
/* CORRECT — each LIKE clause stays on one line; break elsewhere */
WHERE (PARTNAME LIKE '%' OR PART.PARTDES LIKE '%'
OR EPARTDES LIKE '%')
```

Ref: [SDK Additions to Standard SQL Commands](https://prioritysoftware.github.io/sdk/Additions-to-SQL-Commands)

### `UPDATE … FROM ( SELECT … )` — update from a subquery (26.1+)

From **26.1** an `UPDATE` can take its new values from a subquery (a
derived table) in its `FROM` clause. Before 26.1 there is no
`UPDATE … FROM` at all — pre-compute into a variable, or use a cursor
loop for per-row values.
```sql
UPDATE table SET column = expression [, column = expression …]
FROM ( SELECT query ) [ AS alias ]
WHERE condition;
```
- The `WHERE` links the rows being updated to the subquery's rows.
  Rows with no matching subquery row are left unchanged.
- The alias is optional; without one, refer to the subquery's columns
  directly by name.
- The subquery has the same restrictions as the `SELECT` of an
  `INSERT … SELECT` — e.g. no `ORDER BY`.
- The subquery can join several tables with the standard Priority join
  syntax.
- Only the subquery form is documented. A plain table list after
  `FROM` (T-SQL style `UPDATE T1 … FROM T1, T2`) is still unsupported.

```sql
/* Sum and count of the related STACK22 rows, per STACK4 row */
UPDATE STACK4 SET
INTDATA = SUBQ.VAL1,
INTDATA2 = SUBQ.VAL2
FROM (
SELECT STACK22.KEY1,
SUM(STACK22.KEY2) AS 'VAL1',
COUNT(*) AS 'VAL2'
FROM STACK22
GROUP BY KEY1
) AS SUBQ
WHERE STACK4.KEY = SUBQ.KEY1
;
```

The subquery can join several tables:
```sql
/* Only STACK2 rows with TYPE > 0 count toward the total */
UPDATE STACK4 SET
INTDATA3 = SUBQ.TOT
FROM (
SELECT STACK22.KEY1,
SUM(STACK22.INT1 * STACK2.TYPE) AS 'TOT'
FROM STACK22, STACK2
WHERE STACK22.KEY1 <> 0
AND STACK2.ELEMENT = STACK22.KEY1
AND STACK2.ELEMENT <> 0
AND STACK2.TYPE > 0
GROUP BY STACK22.KEY1
) AS SUBQ
WHERE STACK4.KEY = SUBQ.KEY1
;
```
STACK4 rows with no matching subquery row keep their values.

Ref: [SDK Additions to Standard SQL Commands — UPDATE with a Subquery](https://prioritysoftware.github.io/sdk/Additions-to-SQL-Commands)

---

