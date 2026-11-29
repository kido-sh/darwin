/*
 * Copyright 2014-2015 iXsystems, Inc.
 * All rights reserved
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted providing that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
 * STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
 * IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 *
 */

#include <stdlib.h>
#include <vproc_priv.h>
#include <errno.h>
#include <mach/mach.h>
#include <servers/bootstrap.h>
#include <xpc/xpc.h>
#include <stdatomic.h>
#include <bsm/libbsm.h>
#include <Block.h>
#include "vproc.h"
#include "xpc_internal.h"

#define XPC_CONNECTION_NEXT_ID(conn) atomic_fetch_add(&conn->xc_last_id, 1)

static void xpc_connection_recv_message(void *);
static int xpc_send(xpc_connection_t xconn, xpc_object_t message, uint64_t id);
static void xpc_connection_deliver_invalid(struct xpc_connection *conn);
static void xpc_connection_drain_pending(struct xpc_pending_head *drained,
    xpc_object_t err_obj);

OS_OBJECT_OBJC_CLASS_DECL(xpc_connection);

xpc_connection_t
xpc_connection_create(const char *name, dispatch_queue_t targetq)
{
	kern_return_t kr;
	char *qname;
	struct xpc_connection *conn;

	conn = _pd_xpc_object_alloc(&OS_xpc_connection_class, sizeof(struct xpc_connection) - sizeof(struct xpc_object_header));
	if (conn == NULL) {
		errno = ENOMEM;
		return (NULL);
	}

	// calloc'd already, the header holds the isa and the first reference
	conn->xc_xpc_type = XPC_TYPE_CONNECTION;
	conn->xc_name = name != NULL ? strdup(name) : NULL;
	conn->xc_last_id = 1;
	pthread_mutex_init(&conn->xc_lock, NULL);
	TAILQ_INIT(&conn->xc_peers);
	TAILQ_INIT(&conn->xc_pending);

	/* Create send queue */
	asprintf(&qname, "com.ixsystems.xpc.connection.sendq.%p", conn);
	conn->xc_send_queue = dispatch_queue_create(qname, NULL);
	free(qname);

	/* Create recv queue */
	asprintf(&qname, "com.ixsystems.xpc.connection.recvq.%p", conn);
	conn->xc_recv_queue = dispatch_queue_create(qname, NULL);
	free(qname);

	// no queue means a default-priority global queue as on macOS, the main queue deadlocks sync callers on the main thread
	conn->xc_target_queue = targetq ? targetq : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
	dispatch_retain(conn->xc_target_queue);

	/* Receive queue is initially suspended */
	dispatch_suspend(conn->xc_recv_queue);

	/* Create local port */
	kr = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE,
	    &conn->xc_local_port);
	if (kr != KERN_SUCCESS) {
		errno = EPERM;
		xpc_release(conn);
		return (NULL);
	}

	kr = mach_port_insert_right(mach_task_self(), conn->xc_local_port,
	    conn->xc_local_port, MACH_MSG_TYPE_MAKE_SEND);
	if (kr != KERN_SUCCESS) {
		errno = EPERM;
		xpc_release(conn);
		return (NULL);
	}

	return (conn);
}

xpc_connection_t
xpc_connection_create_mach_service(const char *name, dispatch_queue_t targetq,
    uint64_t flags)
{
	kern_return_t kr;
	struct xpc_connection *conn;

	conn = xpc_connection_create(name, targetq);
	if (conn == NULL)
		return (NULL);

	conn->xc_flags = flags;

	if (flags & XPC_CONNECTION_MACH_SERVICE_LISTENER) {
		mach_port_t old_port = conn->xc_local_port;
		mach_port_t service_port = MACH_PORT_NULL;
		kr = bootstrap_check_in(bootstrap_port, name, &service_port);
		if (kr != KERN_SUCCESS) {
			errno = EBUSY;
			xpc_release(conn);
			return (NULL);
		}
		conn->xc_local_port = service_port;
		if (MACH_PORT_VALID(old_port) && old_port != service_port) {
			mach_port_mod_refs(mach_task_self(), old_port,
			    MACH_PORT_RIGHT_SEND, -1);
			mach_port_mod_refs(mach_task_self(), old_port,
			    MACH_PORT_RIGHT_RECEIVE, -1);
		}

		return (conn);
	}

	if (!strcmp(name, "bootstrap")) {
		conn->xc_remote_port = bootstrap_port;
		return (conn);
	}

	kr = bootstrap_look_up(bootstrap_port, name, &conn->xc_remote_port);
	if (kr != KERN_SUCCESS) {
		errno = ENOENT;
		conn->xc_remote_port = MACH_PORT_NULL;
		conn->xc_invalid = true;
	}

	return (conn);
}

xpc_connection_t
xpc_connection_create_from_endpoint(xpc_endpoint_t endpoint)
{
	struct xpc_connection *conn;
	struct xpc_object *xo = (struct xpc_object *)endpoint;

	xpc_assert_nonnull(xo);
	xpc_assert_type(xo, XPC_TYPE_ENDPOINT);

	conn = xpc_connection_create(NULL, NULL);
	if (conn == NULL)
		return (NULL);

	mach_port_t rport = xo->xo_port;
	if (_xpc_retain_send_right(&rport) != 0) {
		conn->xc_remote_port = MACH_PORT_NULL;
		conn->xc_invalid = true;
	} else {
		conn->xc_remote_port = rport;
	}
	return (conn);
}

void
xpc_connection_set_target_queue(xpc_connection_t xconn,
    dispatch_queue_t targetq)
{
	struct xpc_connection *conn;
	dispatch_queue_t newq, oldq;

	debugf("connection=%p", xconn);
	conn = xconn;
	newq = targetq ? targetq : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
	dispatch_retain(newq);
	pthread_mutex_lock(&conn->xc_lock);
	oldq = conn->xc_target_queue;
	conn->xc_target_queue = newq;
	pthread_mutex_unlock(&conn->xc_lock);
	if (oldq != NULL)
		dispatch_release(oldq);
}

void
xpc_connection_set_event_handler(xpc_connection_t xconn,
    xpc_handler_t handler)
{
	struct xpc_connection *conn;
	xpc_handler_t copied, old;

	debugf("connection=%p", xconn);
	conn = xconn;
	copied = handler != NULL ? Block_copy(handler) : NULL;
	pthread_mutex_lock(&conn->xc_lock);
	old = conn->xc_handler;
	conn->xc_handler = copied;
	pthread_mutex_unlock(&conn->xc_lock);
	if (old != NULL)
		Block_release(old);
}

void
xpc_connection_suspend(xpc_connection_t xconn)
{
	struct xpc_connection *conn;
	dispatch_source_t src = NULL;

	conn = xconn;
	pthread_mutex_lock(&conn->xc_lock);
	if (conn->xc_cancelled) {
		pthread_mutex_unlock(&conn->xc_lock);
		return;
	}
	conn->xc_suspend_count++;
	if (conn->xc_started)
		dispatch_suspend(conn->xc_recv_queue);
	src = conn->xc_recv_source;
	if (src != NULL)
		dispatch_retain(src);
	pthread_mutex_unlock(&conn->xc_lock);

	if (src != NULL) {
		dispatch_suspend(src);
		dispatch_release(src);
	}
}

void
xpc_connection_resume(xpc_connection_t xconn)
{
	struct xpc_connection *conn;
	dispatch_source_t resume_src = NULL;

	debugf("connection=%p", xconn);
	conn = xconn;
	pthread_mutex_lock(&conn->xc_lock);
	if (conn->xc_cancelled) {
		pthread_mutex_unlock(&conn->xc_lock);
		return;
	}

	/*
	 * Nothing to listen to on a connection whose service was never found.
	 * Resuming is the point at which a real one would report that, and the
	 * handler is set by now, so tell the caller.
	 */
	if (conn->xc_invalid) {
		conn->xc_started = true;
		pthread_mutex_unlock(&conn->xc_lock);
		xpc_connection_deliver_invalid(conn);
		return;
	}

	/* Create dispatch source for top-level connection */
	if (conn->xc_parent == NULL && conn->xc_recv_source == NULL) {
		dispatch_source_t src = dispatch_source_create(
		    DISPATCH_SOURCE_TYPE_MACH_RECV, conn->xc_local_port, 0,
		    conn->xc_recv_queue);
		if (src != NULL) {
			xpc_retain(conn);
			dispatch_set_context(src, conn);
			dispatch_source_set_event_handler_f(src,
			    xpc_connection_recv_message);
			dispatch_source_set_cancel_handler(src, ^{
				xpc_release(conn);
			});
			conn->xc_recv_source = src;
			dispatch_resume(src);
		}
	}

	if (!conn->xc_started) {
		conn->xc_started = true;
		dispatch_resume(conn->xc_recv_queue);
	} else if (conn->xc_suspend_count > 0) {
		conn->xc_suspend_count--;
		dispatch_resume(conn->xc_recv_queue);
		if (conn->xc_recv_source != NULL) {
			resume_src = conn->xc_recv_source;
			dispatch_retain(resume_src);
		}
	}
	pthread_mutex_unlock(&conn->xc_lock);

	if (resume_src != NULL) {
		dispatch_resume(resume_src);
		dispatch_release(resume_src);
	}
}

void
xpc_connection_send_message(xpc_connection_t xconn,
    xpc_object_t message)
{
	struct xpc_connection *conn;
	uint64_t id;

	conn = xconn;
	pthread_mutex_lock(&conn->xc_lock);
	if (conn->xc_invalid || conn->xc_cancelled) {
		pthread_mutex_unlock(&conn->xc_lock);
		return;
	}
	pthread_mutex_unlock(&conn->xc_lock);

	id = ((struct xpc_object *)message)->xo_seqid;

	if (id == 0)
		id = XPC_CONNECTION_NEXT_ID(conn);

	// the caller may release the message or connection as soon as this returns
	xpc_retain(message);
	xpc_retain(conn);
	dispatch_async(conn->xc_send_queue, ^{
		(void)xpc_send(conn, message, id);
		xpc_release(message);
		xpc_release(conn);
	});
}

void
xpc_connection_send_message_with_reply(xpc_connection_t xconn,
    xpc_object_t message, dispatch_queue_t targetq, xpc_handler_t handler)
{
	struct xpc_connection *conn;
	struct xpc_pending_call *call;
	uint64_t call_id;
	dispatch_queue_t reply_q;
	xpc_handler_t copied_handler;

	conn = xconn;
	copied_handler = Block_copy(handler);

	pthread_mutex_lock(&conn->xc_lock);
	reply_q = targetq ? targetq : conn->xc_target_queue;
	if (reply_q == NULL)
		reply_q = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
	dispatch_retain(reply_q);

	/*
	 * No reply is ever coming for a service that does not exist or a
	 * cancelled connection; fail immediately rather than hanging sync callers.
	 */
	if (conn->xc_invalid || conn->xc_cancelled) {
		pthread_mutex_unlock(&conn->xc_lock);
		dispatch_async(reply_q, ^{
			copied_handler(XPC_ERROR_CONNECTION_INVALID);
			Block_release(copied_handler);
		});
		dispatch_release(reply_q);
		return;
	}

	call = malloc(sizeof(struct xpc_pending_call));
	if (call == NULL) {
		pthread_mutex_unlock(&conn->xc_lock);
		dispatch_async(reply_q, ^{
			copied_handler(XPC_ERROR_CONNECTION_INVALID);
			Block_release(copied_handler);
		});
		dispatch_release(reply_q);
		return;
	}
	call_id = XPC_CONNECTION_NEXT_ID(conn);
	call->xp_id = call_id;
	call->xp_response = NULL;
	call->xp_handler = copied_handler;
	call->xp_queue = reply_q;
	TAILQ_INSERT_TAIL(&conn->xc_pending, call, xp_link);
	pthread_mutex_unlock(&conn->xc_lock);

	/* Retain message and connection until the async send finishes. */
	xpc_retain(message);
	xpc_retain(conn);
	dispatch_async(conn->xc_send_queue, ^{
		int send_err = xpc_send(conn, message, call_id);
		if (send_err != 0) {
			xpc_handler_t fail_handler = NULL;
			dispatch_queue_t fail_queue = NULL;
			struct xpc_pending_call *c;

			pthread_mutex_lock(&conn->xc_lock);
			TAILQ_FOREACH(c, &conn->xc_pending, xp_link) {
				if (c->xp_id == call_id) {
					TAILQ_REMOVE(&conn->xc_pending, c, xp_link);
					fail_handler = c->xp_handler;
					fail_queue = c->xp_queue;
					free(c);
					break;
				}
			}
			pthread_mutex_unlock(&conn->xc_lock);

			if (fail_handler != NULL) {
				xpc_object_t err_obj = (send_err == EPIPE)
				    ? XPC_ERROR_CONNECTION_INTERRUPTED
				    : XPC_ERROR_CONNECTION_INVALID;
				dispatch_async(fail_queue, ^{
					fail_handler(err_obj);
					Block_release(fail_handler);
				});
				dispatch_release(fail_queue);
			}
		}
		xpc_release(message);
		xpc_release(conn);
	});
}

xpc_object_t
xpc_connection_send_message_with_reply_sync(xpc_connection_t conn,
    xpc_object_t message)
{
	__block xpc_object_t result;
	dispatch_semaphore_t sem = dispatch_semaphore_create(0);

	xpc_connection_send_message_with_reply(conn, message, NULL,
	    ^(xpc_object_t o) {
		// the receive path releases o after this block, the caller owns the reply it gets back
		result = xpc_retain(o);
		dispatch_semaphore_signal(sem);
	});

	dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
	dispatch_release(sem);
	return (result);
}

void
xpc_connection_send_barrier(xpc_connection_t xconn, dispatch_block_t barrier)
{
	struct xpc_connection *conn;
	bool cancelled;

	conn = xconn;
	pthread_mutex_lock(&conn->xc_lock);
	cancelled = conn->xc_cancelled;
	pthread_mutex_unlock(&conn->xc_lock);
	if (cancelled) {
		barrier();
		return;
	}
	dispatch_sync(conn->xc_send_queue, barrier);
}

void
xpc_connection_cancel(xpc_connection_t xconn)
{
	struct xpc_connection *conn;
	struct xpc_pending_head drained;
	dispatch_source_t src = NULL;
	xpc_handler_t handler = NULL;
	dispatch_queue_t targetq = NULL;
	int resume_src_count = 0;

	conn = xconn;
	TAILQ_INIT(&drained);
	pthread_mutex_lock(&conn->xc_lock);
	if (conn->xc_cancelled) {
		pthread_mutex_unlock(&conn->xc_lock);
		return;
	}
	conn->xc_cancelled = true;
	src = conn->xc_recv_source;
	if (src != NULL) {
		dispatch_retain(src);
		resume_src_count = conn->xc_suspend_count;
	}
	if (!conn->xc_started && conn->xc_recv_queue != NULL) {
		conn->xc_started = true;
		dispatch_resume(conn->xc_recv_queue);
	}
	while (conn->xc_suspend_count > 0) {
		if (conn->xc_recv_queue != NULL)
			dispatch_resume(conn->xc_recv_queue);
		conn->xc_suspend_count--;
	}
	TAILQ_CONCAT(&drained, &conn->xc_pending, xp_link);
	if (conn->xc_handler != NULL) {
		handler = Block_copy(conn->xc_handler);
		targetq = conn->xc_target_queue;
		if (targetq != NULL)
			dispatch_retain(targetq);
	}
	pthread_mutex_unlock(&conn->xc_lock);

	if (src != NULL) {
		dispatch_source_cancel(src);
		while (resume_src_count > 0) {
			dispatch_resume(src);
			resume_src_count--;
		}
		dispatch_release(src);
	}
	xpc_connection_drain_pending(&drained, XPC_ERROR_CONNECTION_INVALID);
	if (handler != NULL) {
		dispatch_queue_t q = targetq ? targetq
		    : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
		dispatch_async(q, ^{
			handler(XPC_ERROR_CONNECTION_INVALID);
			Block_release(handler);
		});
		if (targetq != NULL)
			dispatch_release(targetq);
	}
}

const char *
xpc_connection_get_name(xpc_connection_t connection)
{
	struct xpc_connection *conn;

	conn = connection;
	return (conn->xc_name);
}

uid_t
xpc_connection_get_euid(xpc_connection_t xconn)
{
	struct xpc_connection *conn;

	conn = xconn;
	return (conn->xc_remote_euid);
}

gid_t
xpc_connection_get_egid(xpc_connection_t xconn)
{
	struct xpc_connection *conn;

	conn = xconn;
	return (conn->xc_remote_guid);
}

pid_t
xpc_connection_get_pid(xpc_connection_t xconn)
{
	struct xpc_connection *conn;

	conn = xconn;
	return (conn->xc_remote_pid);
}

au_asid_t
xpc_connection_get_asid(xpc_connection_t xconn)
{
	struct xpc_connection *conn;

	conn = xconn;
	return (conn->xc_remote_asid);
}

void
xpc_connection_set_context(xpc_connection_t xconn, void *ctx)
{
	struct xpc_connection *conn;

	conn = xconn;
	conn->xc_context = ctx;
}

void *
xpc_connection_get_context(xpc_connection_t xconn)
{
	struct xpc_connection *conn;

	conn = xconn;
	return (conn->xc_context);
}

void
xpc_connection_set_finalizer_f(xpc_connection_t connection,
    xpc_finalizer_t finalizer)
{
	struct xpc_connection *conn;

	conn = connection;
	conn->xc_finalizer = finalizer;
}

xpc_endpoint_t
xpc_endpoint_create(xpc_connection_t connection)
{
	struct xpc_connection *conn;
	xpc_u val;

	conn = connection;
	val.port = conn->xc_local_port;
	if (_xpc_retain_send_right(&val.port) != 0)
		return (NULL);
	struct xpc_object *ep = _xpc_prim_create(XPC_TYPE_ENDPOINT, val, 0);
	if (ep == NULL && MACH_PORT_VALID(val.port))
		(void)mach_port_deallocate(mach_task_self(), val.port);
	return ((xpc_endpoint_t)ep);
}

void
xpc_main(xpc_connection_handler_t handler)
{
	(void)handler;

	dispatch_main();
}

static _Atomic bool xpc_exit_when_clean;

void
xpc_transaction_begin(void)
{
	vproc_transaction_begin(NULL);
}

void
xpc_transaction_end(void)
{
	vproc_transaction_end(NULL, NULL);
	if (xpc_exit_when_clean && _vproc_transaction_count() == 0)
		exit(EXIT_SUCCESS);
}

// the process exits as soon as no transaction is open, now if none is
void
xpc_transaction_exit_clean(void)
{
	xpc_exit_when_clean = true;
	if (_vproc_transaction_count() == 0)
		exit(EXIT_SUCCESS);
}

static int
xpc_send(xpc_connection_t xconn, xpc_object_t message, uint64_t id)
{
	struct xpc_connection *conn;
	int error_code;
	bool cancelled;

	debugf("connection=%p, message=%p, id=%llu", xconn, message, id);

	conn = xconn;
	pthread_mutex_lock(&conn->xc_lock);
	cancelled = conn->xc_cancelled || conn->xc_invalid;
	pthread_mutex_unlock(&conn->xc_lock);
	if (cancelled)
		return (ECANCELED);

	error_code = xpc_pipe_send(message, conn->xc_remote_port,
	    conn->xc_local_port, id);

	if (error_code != 0)
		debugf("send failed, errno=%s", strerror(error_code));
	return (error_code);
}

static void
xpc_connection_set_credentials(struct xpc_connection *conn, audit_token_t *tok)
{
	if (tok == NULL)
		return;

	// Yuck. We really shouldn't be taking this kind of dependency
	// on the internal guts of the audit_token_t. However, that being
	// said, there is no other way to extract the salient data from the
	// token. I cannot link to libbsm and use the official APIs, because
	// libbsm is a higher-level API than libxpc. This is a layering violation.
	// Nor do I consider it acceptable to dlopen() libbsm at runtime, as that
	// would be practically the same thing (xpc_connection_set_credentials()
	// is frequently called AFAICT).

	// This code came from openbsm/libbsm/bsm_wrappers.c in OpenBSM-21.
	conn->xc_remote_euid = tok->val[1];
	conn->xc_remote_guid = tok->val[2];
	conn->xc_remote_pid = tok->val[5];
	conn->xc_remote_asid = tok->val[6];
	conn->xc_remote_audit_token = *tok;
}

// the token of the peer's last message, all zeroes before one arrives
void
xpc_connection_get_audit_token(xpc_connection_t xconn, audit_token_t *token)
{
	struct xpc_connection *conn = (struct xpc_connection *)xconn;

	if (token != NULL)
		*token = conn->xc_remote_audit_token;
}

// a connection starts inactive, activating it is its first resume
void
xpc_connection_activate(xpc_connection_t xconn)
{
	xpc_connection_resume(xconn);
}

static void
xpc_connection_recv_message(void *context)
{
	struct xpc_pending_call *call;
	struct xpc_connection *conn, *peer;
	xpc_object_t result;
	mach_port_t remote;
	kern_return_t kr;
	uint64_t id;
	bool cancelled;

	debugf("connection=%p", context);

	conn = context;
	pthread_mutex_lock(&conn->xc_lock);
	cancelled = conn->xc_cancelled;
	pthread_mutex_unlock(&conn->xc_lock);
	if (cancelled)
		return;

	kr = xpc_pipe_receive(conn->xc_local_port, &remote, &result, &id);
	if (kr != KERN_SUCCESS)
		return;

	debugf("message=%p, id=%llu, remote=<%d>", result, id, remote);

	if (conn->xc_flags & XPC_CONNECTION_MACH_SERVICE_LISTENER) {
		struct xpc_connection *found_peer = NULL;

		pthread_mutex_lock(&conn->xc_lock);
		if (conn->xc_cancelled) {
			pthread_mutex_unlock(&conn->xc_lock);
			xpc_release(result);
			return;
		}
		TAILQ_FOREACH(peer, &conn->xc_peers, xc_link) {
			if (remote == peer->xc_remote_port) {
				found_peer = peer;
				xpc_retain(found_peer);
				break;
			}
		}
		pthread_mutex_unlock(&conn->xc_lock);

		if (found_peer != NULL) {
			xpc_handler_t peer_handler = NULL;
			dispatch_queue_t peer_q = NULL;

			pthread_mutex_lock(&found_peer->xc_lock);
			if (!found_peer->xc_cancelled && found_peer->xc_handler != NULL) {
				peer_handler = Block_copy(found_peer->xc_handler);
				peer_q = found_peer->xc_target_queue;
				if (peer_q != NULL)
					dispatch_retain(peer_q);
			}
			pthread_mutex_unlock(&found_peer->xc_lock);

			if (peer_handler == NULL || peer_q == NULL) {
				if (peer_handler != NULL)
					Block_release(peer_handler);
				if (peer_q != NULL)
					dispatch_release(peer_q);
				xpc_release(result);
				xpc_release(found_peer);
				return;
			}

			((struct xpc_object *)result)->xo_remote_connection = found_peer;
			dispatch_async(peer_q, ^{
				peer_handler(result);
				Block_release(peer_handler);
				xpc_release(result);
				xpc_release(found_peer);
			});
			dispatch_release(peer_q);
			return;
		}

		debugf("new peer on port <%u>", remote);

		/* New peer: transfer remote send right from result to peer */
		peer = xpc_connection_create(NULL, NULL);
		if (peer == NULL) {
			xpc_release(result);
			return;
		}
		peer->xc_parent = conn;
		peer->xc_remote_port = remote;
		((struct xpc_object *)result)->xo_rport = MACH_PORT_NULL;
		peer->xc_last_id = (1ULL << 63);
		xpc_connection_set_credentials(peer,
		    ((struct xpc_object *)result)->xo_audit_token);

		xpc_handler_t listener_handler = NULL;
		dispatch_queue_t listener_q = NULL;
		pthread_mutex_lock(&conn->xc_lock);
		if (conn->xc_cancelled) {
			pthread_mutex_unlock(&conn->xc_lock);
			xpc_release(peer);
			xpc_release(result);
			return;
		}
		TAILQ_INSERT_TAIL(&conn->xc_peers, peer, xc_link);
		xpc_retain(peer);
		if (conn->xc_handler != NULL) {
			listener_handler = Block_copy(conn->xc_handler);
			listener_q = conn->xc_target_queue;
			if (listener_q != NULL)
				dispatch_retain(listener_q);
		}
		pthread_mutex_unlock(&conn->xc_lock);

		((struct xpc_object *)result)->xo_remote_connection = peer;

		if (listener_handler == NULL || listener_q == NULL) {
			if (listener_handler != NULL)
				Block_release(listener_handler);
			if (listener_q != NULL)
				dispatch_release(listener_q);
			xpc_release(result);
			xpc_release(peer);
			return;
		}

		// the listener sets the peer's handler and queue, so its first message waits for that
		dispatch_async(listener_q, ^{
			listener_handler(peer);
			Block_release(listener_handler);

			xpc_handler_t peer_handler = NULL;
			dispatch_queue_t peer_q = NULL;
			pthread_mutex_lock(&peer->xc_lock);
			if (!peer->xc_cancelled && peer->xc_handler != NULL) {
				peer_handler = Block_copy(peer->xc_handler);
				peer_q = peer->xc_target_queue;
				if (peer_q != NULL)
					dispatch_retain(peer_q);
			}
			pthread_mutex_unlock(&peer->xc_lock);

			if (peer_handler == NULL || peer_q == NULL) {
				if (peer_handler != NULL)
					Block_release(peer_handler);
				if (peer_q != NULL)
					dispatch_release(peer_q);
				xpc_release(result);
				xpc_release(peer);
				return;
			}
			dispatch_async(peer_q, ^{
				peer_handler(result);
				Block_release(peer_handler);
				xpc_release(result);
				xpc_release(peer);
			});
			dispatch_release(peer_q);
		});
		dispatch_release(listener_q);

	} else {
		xpc_connection_set_credentials(conn,
		    ((struct xpc_object *)result)->xo_audit_token);
		((struct xpc_object *)result)->xo_remote_connection = conn;

		xpc_handler_t reply_handler = NULL;
		dispatch_queue_t reply_queue = NULL;
		xpc_handler_t conn_handler = NULL;
		dispatch_queue_t conn_q = NULL;

		pthread_mutex_lock(&conn->xc_lock);
		TAILQ_FOREACH(call, &conn->xc_pending, xp_link) {
			if (call->xp_id == id) {
				TAILQ_REMOVE(&conn->xc_pending, call, xp_link);
				reply_handler = call->xp_handler;
				reply_queue = call->xp_queue;
				free(call);
				break;
			}
		}
		if (reply_handler == NULL && !conn->xc_cancelled && conn->xc_handler != NULL) {
			conn_handler = Block_copy(conn->xc_handler);
			conn_q = conn->xc_target_queue;
			if (conn_q != NULL)
				dispatch_retain(conn_q);
		}
		pthread_mutex_unlock(&conn->xc_lock);

		if (reply_handler != NULL) {
			xpc_retain(conn);
			dispatch_async(reply_queue, ^{
				reply_handler(result);
				Block_release(reply_handler);
				xpc_release(result);
				xpc_release(conn);
			});
			dispatch_release(reply_queue);
			return;
		}

		if (conn_handler != NULL && conn_q != NULL) {
			xpc_retain(conn);
			dispatch_async(conn_q, ^{
				conn_handler(result);
				Block_release(conn_handler);
				xpc_release(result);
				xpc_release(conn);
			});
			dispatch_release(conn_q);
		} else {
			if (conn_handler != NULL)
				Block_release(conn_handler);
			if (conn_q != NULL)
				dispatch_release(conn_q);
			xpc_release(result);
		}
	}
}

static void
xpc_connection_drain_pending(struct xpc_pending_head *drained,
    xpc_object_t err_obj)
{
	struct xpc_pending_call *call, *tmp;
	xpc_handler_t handler;
	dispatch_queue_t q;

	TAILQ_FOREACH_SAFE(call, drained, xp_link, tmp) {
		TAILQ_REMOVE(drained, call, xp_link);
		handler = call->xp_handler;
		q = call->xp_queue;
		free(call);
		if (handler != NULL) {
			dispatch_queue_t dq = q ? q
			    : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
			dispatch_async(dq, ^{
				handler(err_obj);
				Block_release(handler);
			});
		}
		if (q != NULL)
			dispatch_release(q);
	}
}

static void
xpc_connection_deliver_invalid(struct xpc_connection *conn)
{
	struct xpc_pending_head drained;
	xpc_handler_t handler = NULL;
	dispatch_queue_t targetq = NULL;

	TAILQ_INIT(&drained);
	pthread_mutex_lock(&conn->xc_lock);
	conn->xc_invalid = true;
	TAILQ_CONCAT(&drained, &conn->xc_pending, xp_link);
	if (conn->xc_handler != NULL) {
		handler = Block_copy(conn->xc_handler);
		targetq = conn->xc_target_queue;
		if (targetq != NULL)
			dispatch_retain(targetq);
	}
	pthread_mutex_unlock(&conn->xc_lock);

	xpc_connection_drain_pending(&drained, XPC_ERROR_CONNECTION_INVALID);

	if (handler != NULL) {
		dispatch_queue_t q = targetq ? targetq
		    : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
		dispatch_async(q, ^{
			handler(XPC_ERROR_CONNECTION_INVALID);
			Block_release(handler);
		});
		if (targetq != NULL)
			dispatch_release(targetq);
	}
}

__private_extern__ void
xpc_connection_destroy(struct xpc_connection *conn)
{
	struct xpc_pending_call *call, *call_tmp;
	struct xpc_connection *peer, *peer_tmp;

	if (conn->xc_finalizer != NULL)
		conn->xc_finalizer(conn->xc_context);

	TAILQ_FOREACH_SAFE(call, &conn->xc_pending, xp_link, call_tmp) {
		TAILQ_REMOVE(&conn->xc_pending, call, xp_link);
		if (call->xp_handler != NULL)
			Block_release(call->xp_handler);
		if (call->xp_queue != NULL)
			dispatch_release(call->xp_queue);
		free(call);
	}
	pthread_mutex_destroy(&conn->xc_lock);

	TAILQ_FOREACH_SAFE(peer, &conn->xc_peers, xc_link, peer_tmp) {
		TAILQ_REMOVE(&conn->xc_peers, peer, xc_link);
		xpc_release(peer);
	}

	if (conn->xc_handler != NULL)
		Block_release(conn->xc_handler);
	if (conn->xc_recv_source != NULL)
		dispatch_release(conn->xc_recv_source);
	if (conn->xc_send_queue != NULL)
		dispatch_release(conn->xc_send_queue);
	if (conn->xc_recv_queue != NULL) {
		if (!conn->xc_started)
			dispatch_resume(conn->xc_recv_queue);
		while (conn->xc_suspend_count > 0) {
			dispatch_resume(conn->xc_recv_queue);
			conn->xc_suspend_count--;
		}
		dispatch_release(conn->xc_recv_queue);
	}
	if (conn->xc_target_queue != NULL)
		dispatch_release(conn->xc_target_queue);
	if (MACH_PORT_VALID(conn->xc_local_port)) {
		mach_port_type_t ltype = 0;
		(void)mach_port_type(mach_task_self(), conn->xc_local_port, &ltype);
		if (ltype & MACH_PORT_TYPE_SEND)
			(void)mach_port_deallocate(mach_task_self(), conn->xc_local_port);
		if (ltype & MACH_PORT_TYPE_RECEIVE)
			(void)mach_port_mod_refs(mach_task_self(), conn->xc_local_port,
			    MACH_PORT_RIGHT_RECEIVE, -1);
	}
	if (MACH_PORT_VALID(conn->xc_remote_port))
		(void)mach_port_deallocate(mach_task_self(), conn->xc_remote_port);
	free((void *)conn->xc_name);
}

void
xpc_create_from_plist(void)
{
	xpc_api_misuse("%s: Function unimplemented", __FUNCTION__);
}
