def default_value($field):
  if $field | has("default") then $field.default else "" end | tostring;

def value($field; $remote):
  if $source == "env" then
    (env[$field.name] // "") |
    if . == "" then default_value($field) else . end
  elif ($remote[$field.name] == null) then default_value($field)
  else
    $remote[$field.name] |
    if $field.type == "checkbox" then
      if . == true or . == false or . == "true" or . == "false" then tostring
      else error("expected a boolean for " + $field.name) end
    elif type == "string" then .
    else error("expected a string for " + $field.name) end
  end;

(if $source == "env" then {}
 elif length == 1 and (.[0] | type) == "object" then .[0]
 else error("expected one configuration object")
 end) as $remote |
reduce $form[0].fields[] as $field ({}; .[$field.name] = value($field; $remote)) |
if $source == "env" and .SHM_URL == "" then .SHM_URL = (env.SHM_HOST // "") else . end |
if $source == "shm" then
  if .SHM_URL | test("^https?://([a-zA-Z0-9._-]+|\\[[0-9a-fA-F:.]+\\])(:[0-9]+)?/?\\z") then .SHM_URL |= sub("/$"; "")
  else error("SHM_URL must be an HTTP(S) origin") end |
  if .SHM_BASE_PATH == "" then .SHM_BASE_PATH = "/" else . end |
  if .SHM_BASE_PATH | test("^/([a-zA-Z0-9_~-][a-zA-Z0-9._~-]*(/[a-zA-Z0-9_~-][a-zA-Z0-9._~-]*)*)?\\z") then .
  else error("SHM_BASE_PATH must be / or a path without a trailing slash") end
else . end
