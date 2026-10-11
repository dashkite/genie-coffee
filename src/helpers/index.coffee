import FS from "node:fs/promises"
import { spawn } from "node:child_process"

exists = ( path ) ->
  try
    await FS.readFile path
    true
  catch
    false

sh = ( action, options = {} ) ->
  new Promise ( resolve, reject ) ->
    child = spawn action, Object.assign { shell: true, stdio: "inherit" }, options
    child.on "close", ( code ) ->
      if code == 0
        resolve code
      else
        reject new Error "Command failed with exit code #{ code }: #{ action }"
    child.on "error", reject

export { exists, sh }