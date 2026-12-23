(** HTTP through the modules of Node.js. *)

let get : string -> (string * string) array -> float -> Json.t Js.Promise.t =
  [%mel.raw
    {|(url, headers, timeout) => new Promise((resolve, reject) => {
	const http = process.getBuiltinModule(url.startsWith('https') ? 'node:https' : 'node:http');
	const failed = error => resolve({ message: error.message });
	const request = http.get(url, { headers: Object.fromEntries(headers), timeout }, response => {
		const { statusCode: status = 0, headers: { etag, location } } = response;
		const answer = body => resolve({
			status, etag, body,
			location: location === undefined || location.startsWith('http') ? location : new URL(location, url).href,
		});
		if (status < 200 || status >= 300) {
			response.resume();
			try {
				answer('');
			} catch (error) {
				failed(error);
			}
			return;
		}
		let body = '';
		response.setEncoding('utf8');
		response.on('data', chunk => { body += chunk; });
		response.on('end', () => answer(body));
		response.on('error', failed);
	});
	request.on('error', failed);
	request.on('timeout', () => {
		request.destroy();
		resolve(undefined);
	});
})|}]

let outcome answer : Task.outcome =
  if Json.is_undefined answer then Timed_out
  else
    match Input.text "message" answer with
    | Some message -> Failed message
    | None ->
        Answer
          {
            status = Input.the_id "status" answer;
            etag = Input.text "etag" answer;
            location = Input.text "location" answer;
            body = Input.the_text "body" answer;
          }

let rec run = function
  | Task.Done value -> Js.Promise.resolve value
  | Fetch ({ url; headers; timeout }, rest) ->
      get url (Array.of_list headers) timeout
      |> Js.Promise.then_ (fun answer -> run (rest (outcome answer)))
