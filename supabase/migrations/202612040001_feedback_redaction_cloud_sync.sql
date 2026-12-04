begin;

create or replace function feedback_private.has_recovery_code(raw_text text)
returns boolean language plpgsql immutable set search_path = '' as $$
declare
  alphabet constant text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  -- ECMAScript \s plus the hyphen, matching the Dart recovery-code boundary.
  separators constant text := U&'\0009\000A\000B\000C\000D\0020\00A0\1680\2000-\200A\2028\2029\202F\205F\3000\FEFF-';
  segment text;
  tokens text[];
  first_token integer;
  last_token integer;
  symbols integer;
  token text;
  candidate text;
  i integer;
  symbol integer;
  parity integer;
  pending integer;
  bits integer;
  byte_index integer;
  payload bytea;
begin
  if raw_text is null or char_length(raw_text) < 54 then
    return false;
  end if;
  -- ASCII alphanumeric boundaries prevent accepting part of an attached word.
  foreach segment in array regexp_split_to_array(raw_text collate "C", '[^0-9A-Za-z' || separators || ']+') loop
    if char_length(segment) < 54 then
      continue;
    end if;
    tokens := regexp_split_to_array(segment collate "C", '[' || separators || ']+');
    first_token := 1;
    symbols := 0;
    for last_token in 1..cardinality(tokens) loop
      token := upper(tokens[last_token] collate "C");
      if token = '' or token collate "C" ~ '[^0-9A-HJKMNP-TV-Z]' then
        first_token := last_token + 1;
        symbols := 0;
        continue;
      end if;
      symbols := symbols + length(token);
      while symbols > 54 loop
        symbols := symbols - length(tokens[first_token]);
        first_token := first_token + 1;
      end loop;
      if symbols <> 54 then
        continue;
      end if;

      candidate := upper(array_to_string(tokens[first_token:last_token], '') collate "C");
      payload := decode(repeat('00', 33), 'hex');
      byte_index := 0;
      pending := 0;
      bits := 0;
      parity := 0;
      for i in 1..54 loop
        symbol := strpos(alphabet, substr(candidate, i, 1)) - 1;
        parity := parity # symbol;
        if i = 54 then exit; end if;
        pending := (pending << 5) | symbol;
        bits := bits + 5;
        if bits >= 8 then
          bits := bits - 8;
          payload := set_byte(payload, byte_index, (pending >> bits) & 255);
          byte_index := byte_index + 1;
          pending := pending & ((1 << bits) - 1);
        end if;
      end loop;
      if parity = 0 and pending = 0
         and get_byte(extensions.digest(substring(payload from 1 for 32), 'sha256'), 0) = get_byte(payload, 32) then
        return true;
      end if;
    end loop;
  end loop;
  return false;
end;
$$;

create or replace function feedback_private.has_sensitive_text(raw_text text)
returns boolean language sql immutable set search_path = '' as $$
  select raw_text collate "C" ~* '(JSESSIONID|vc3|_d|UID|FID|password|passwd|Authorization|Cookie|密码|学号|账号)[ \t\n]*[:=：][ \t\n]*[^ \t\n]'
      or raw_text collate "C" ~* '(^|[^a-z0-9_])Bearer[ \t\n]+[A-Za-z0-9._~+/-]{12,}=*'
      or raw_text collate "C" ~* '(^|[^a-z0-9./@-])(?:https?://)?([a-z0-9-]+\.)*(chaoxing\.com|xueyinonline\.com)(:[0-9]{1,5})?(/[^ \t\n]*)?[?&](enc|token|sign|_d|vc3)='
      or translate(raw_text, E'\t\n', '') collate "C" ~ '[[:cntrl:]]'
      or raw_text ~ U&'[\0080-\009F\200B\200E\200F\202A-\202E\2060-\206F\FEFF]'
      or raw_text collate "C" ~* $re$(?<![a-z0-9_-])(?:x-sync-auth|vault[_-]?auth[_-]?key|auth[_-]?proof|data[_-]?enc[_-]?key|(?:cloud[_-]?sync[_-]?)?master[_-]?key(?:_[a-f0-9]{64}(?:_alternate)?)?|(?:cloud[_-]?sync[_-]?)?recovery[_-]?code)["']?[ \t\n]*[:=：][ \t\n]*(?:\[REDACTED\]|"(?:\\.|[^"\\\n])*(?:"|$)|'(?:\\.|[^'\\\n])*(?:'|$)|[^\s,;}\]]+)$re$
      or feedback_private.has_recovery_code(raw_text);
$$;

create or replace function feedback_private.has_sensitive_diagnostics(raw_text text)
returns boolean language sql immutable set search_path = '' as $$
  select feedback_private.has_sensitive_text(raw_text)
      or raw_text collate "C" ~ $re$[A-Za-z0-9.!#$%&*+/=?^_{}|~-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$re$
      or raw_text collate "C" ~ $re$(?<![0-9])1[3-9][0-9]{9}(?![0-9])$re$
      or raw_text collate "C" ~* $re$(JSESSIONID|vc3|_d|UID|FID|password|passwd|authorization|cookie|bearer|access[_-]?token|refresh[_-]?token|token|api[_-]?key|session([_-]?id)?|secret|student[_-]?id|account|credential|密码|学号|账号|凭据|口令)["']?[ \t\n]*[:=：][ \t\n]*[^ \t\n,;}\]]$re$
      or raw_text collate "C" ~* $re$(^|[^a-z0-9_])Bearer[ \t\n]+[A-Za-z0-9._~+/-]+$re$
      or raw_text collate "C" ~* $re$https?://[^[:space:]<>"'\\]+$re$
      or raw_text collate "C" ~* $re$[?&#]([^[:space:]<>"'\\=&#?]*%[0-9a-f]{2}[^[:space:]<>"'\\=&#?]*|enc|sign(ature)?|sig|token|access[_-]?token|refresh[_-]?token|api[_-]?key|session([_-]?id)?|secret|credential|authorization|bearer|cookie|password|passwd|jsessionid|_d|vc3|uid|fid|x-amz-[a-z0-9-]+|x-goog-[a-z0-9-]+)=$re$;
$$;

revoke all on function feedback_private.has_recovery_code(text),
  feedback_private.has_sensitive_text(text),
  feedback_private.has_sensitive_diagnostics(text)
  from public, anon, authenticated, service_role;

commit;
