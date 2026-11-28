import FlickCore

/// Admin calls: a 401 is as final as a 403 (desktop `Error::Forbidden`), never a sign-in retry.
func adminCall<T>(_ body: () async throws(FlickError) -> T) async throws(FlickError) -> T {
    do { return try await body() } catch .unauthorized {
        throw .forbidden(FlickCode.authForbidden.tag("The server does not allow this for your account."))
    }
}
