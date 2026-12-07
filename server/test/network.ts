import { setupNetwork } from "@msw/cloudflare";
import { env } from "cloudflare:workers";
import { http, type DefaultBodyType, type StrictRequest } from "msw";
import { IBU_BASE_URL } from "../src/ibu";

/** The Worker's outbound requests, to APNs and the IBU API: a test answers them all, none reaches the network. */
export const network = setupNetwork();
network.configure({ onUnhandledFrame: "error" });

/**
 * Answers every outbound request with `respond`, ahead of the answers set up earlier in the
 * test: returning nothing hands the request on to them. As the IBU API does, a request to it
 * without the `IBU_API_KEY` secret gets a 401 before `respond` sees it.
 */
export function answer(
  respond: (request: StrictRequest<DefaultBodyType>) => Response | undefined | Promise<Response | undefined>,
): void {
  network.use(http.all("*", ({ request }) => refusedByIBU(request) ?? respond(request)));
}

function refusedByIBU(request: StrictRequest<DefaultBodyType>): Response | undefined {
  if (!request.url.startsWith(IBU_BASE_URL) || request.headers.get("apikey") === env.IBU_API_KEY) return undefined;
  return new Response(null, { status: 401 });
}
