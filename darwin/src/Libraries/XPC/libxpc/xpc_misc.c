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

#include <sys/types.h>
#include <sys/errno.h>
#include <sys/sbuf.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/notify.h>
#include <mach/message.h>
#include <xpc/launchd.h>
#include <assert.h>
#include <syslog.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <uuid/uuid.h>
#include <stdatomic.h>

#include "xpc_internal.h"

#define MAX_RECV 8192
#define XPC_RECV_SIZE			\
    MAX_RECV - 				\
    sizeof(mach_msg_header_t) - 	\
    sizeof(mach_msg_trailer_t) - 	\
    sizeof(uint64_t) - 			\
    sizeof(size_t)

struct xpc_message {
	mach_msg_header_t header;
	mach_msg_body_t body;
	mach_msg_ool_descriptor_t ool_data;
	mach_msg_ool_ports_descriptor_t ool_ports;
	uint64_t id;
	mach_msg_trailer_t trailer;
};

struct xpc_port_set {
	mach_port_t *buffer;
	int64_t buffer_size;
	int64_t port_count;
	int error;
};

static void xpc_copy_description_level(xpc_object_t obj, struct sbuf *sbuf, int level);

static void
xpc_dictionary_destroy(struct xpc_object *dict)
{
	struct xpc_dict_head *head;
	struct xpc_dict_pair *p, *ptmp;

	head = &dict->xo_dict;

	TAILQ_FOREACH_SAFE(p, head, xo_link, ptmp) {
		TAILQ_REMOVE(head, p, xo_link);
		xpc_release(p->value);
		free((void *)p->key);
		free(p);
	}
}

static void
xpc_array_destroy(struct xpc_object *dict)
{
	struct xpc_object *p, *ptmp;
	struct xpc_array_head *head;

	head = &dict->xo_array;

	TAILQ_FOREACH_SAFE(p, head, xo_link, ptmp) {
		TAILQ_REMOVE(head, p, xo_link);
		xpc_release(p);
	}
}

void
xpc_object_destroy(struct xpc_object *xo)
{
	if (xo->xo_xpc_type == XPC_TYPE_DICTIONARY)
		xpc_dictionary_destroy(xo);

	if (xo->xo_xpc_type == XPC_TYPE_ARRAY)
		xpc_array_destroy(xo);

	if (xo->xo_xpc_type == XPC_TYPE_STRING)
		free(xo->xo_u.str);

	if (xo->xo_xpc_type == XPC_TYPE_DATA)
		free((void *)xo->xo_u.ptr);

	if ((xo->xo_xpc_type == XPC_TYPE_ENDPOINT || xo->xo_xpc_type == XPC_TYPE_FD) &&
	    MACH_PORT_VALID(xo->xo_port)) {
		(void)mach_port_deallocate(mach_task_self(), xo->xo_port);
		xo->xo_port = MACH_PORT_NULL;
	}

	if (MACH_PORT_VALID(xo->xo_rport)) {
		(void)mach_port_deallocate(mach_task_self(), xo->xo_rport);
		xo->xo_rport = MACH_PORT_NULL;
	}

	if (xo->xo_audit_token != NULL)
		free(xo->xo_audit_token);
}

xpc_object_t
xpc_retain(xpc_object_t obj)
{
	return _pd_xpc_retain(obj);
}

void
xpc_release(xpc_object_t obj)
{
	_pd_xpc_release(obj);
}

static const char *xpc_errors[] = {
	"No Error Found",
	"No Memory",
	"Invalid Argument",
	"No Such Process"
};


const char *
xpc_strerror(int error)
{

	if (error > EXMAX || error < 0)
		return "BAD ERROR";
	return (xpc_errors[error]);
}

static void
xpc_copy_description_level(xpc_object_t obj, struct sbuf *sbuf, int level)
{
	struct xpc_object *xo = obj;

	if (obj == NULL) {
		sbuf_printf(sbuf, "<null value>\n");
		return;
	}

	sbuf_printf(sbuf, "(%s) ", _xpc_get_type_name(obj));

	if (xo->xo_xpc_type == XPC_TYPE_DICTIONARY || xo->xo_xpc_type == XPC_TYPE_ERROR) {
		sbuf_printf(sbuf, "\n");
		xpc_dictionary_apply(xo, ^(const char *k, xpc_object_t v) {
			sbuf_printf(sbuf, "%*s\"%s\": ", level * 4, " ", k);
			xpc_copy_description_level(v, sbuf, level + 1);
			return ((bool)true);
		});
	} else if (xo->xo_xpc_type == XPC_TYPE_ARRAY) {
		sbuf_printf(sbuf, "\n");
		xpc_array_apply(xo, ^(size_t idx, xpc_object_t v) {
			sbuf_printf(sbuf, "%*s%ld: ", level * 4, " ", idx);
			xpc_copy_description_level(v, sbuf, level + 1);
			return ((bool)true);
		});
	} else if (xo->xo_xpc_type == XPC_TYPE_BOOL) {
		sbuf_printf(sbuf, "%s\n", xpc_bool_get_value(obj) ? "true" : "false");
	} else if (xo->xo_xpc_type == XPC_TYPE_STRING) {
		sbuf_printf(sbuf, "\"%s\"\n", xpc_string_get_string_ptr(obj));
	} else if (xo->xo_xpc_type == XPC_TYPE_INT64) {
		sbuf_printf(sbuf, "0x%llX\n", xpc_int64_get_value(obj));
	} else if (xo->xo_xpc_type == XPC_TYPE_UINT64) {
		sbuf_printf(sbuf, "0x%llX\n", xpc_uint64_get_value(obj));
	} else if (xo->xo_xpc_type == XPC_TYPE_DATE) {
		sbuf_printf(sbuf, "%llu\n", xpc_date_get_value(obj));
	} else if (xo->xo_xpc_type == XPC_TYPE_UUID) {
		uuid_t id;
		uuid_string_t uuid_str;
		memcpy(id, xpc_uuid_get_bytes(obj), sizeof(uuid_t));
		uuid_unparse_upper(id, uuid_str);
		sbuf_printf(sbuf, "%s\n", uuid_str);
		free(uuid_str);
	} else if (xo->xo_xpc_type == XPC_TYPE_ENDPOINT) {
		sbuf_printf(sbuf, "<%lld>\n", xo->xo_int);
	} else if (xo->xo_xpc_type == XPC_TYPE_NULL) {
		sbuf_printf(sbuf, "<null>\n");
	} else if (xo->xo_xpc_type == XPC_TYPE_DATA) {
		sbuf_printf(sbuf, "<%zu bytes>\n", xpc_data_get_length(obj));
	} else {
		// the type name is already printed; a description must not abort the process (trustd logs certificates)
		sbuf_printf(sbuf, "\n");
	}
}

extern struct sbuf *sbuf_new_auto(void);

char *
xpc_copy_description(xpc_object_t obj)
{
	char *result;
	struct sbuf *sbuf;

	sbuf = sbuf_new_auto();
	xpc_copy_description_level(obj, sbuf, 0);
	sbuf_finish(sbuf);
	result = strdup(sbuf_data(sbuf));
	sbuf_delete(sbuf);

	return (result);
}

xpc_object_t
xpc_copy_entitlement_for_token(const char *key __unused, audit_token_t *token __unused)
{
	xpc_u val;

	val.b = true;
	return (_xpc_prim_create(XPC_TYPE_BOOL, val,0));
}

extern kern_return_t
mach_msg_send(mach_msg_header_t *header);

/*
 * Acquire one send right without aborting on dead names or peer death races.
 * Fileports and forwarded endpoints only hold a send right, so bump via
 * mach_port_mod_refs instead of MAKE_SEND when a send right already exists.
 */
__private_extern__ int
_xpc_retain_send_right(mach_port_t *port)
{
	mach_port_type_t ptype = 0;
	kern_return_t kr;

	if (port == NULL || !MACH_PORT_VALID(*port))
		return (0);

	kr = mach_port_type(mach_task_self(), *port, &ptype);
	if (kr != KERN_SUCCESS) {
		*port = MACH_PORT_DEAD;
		return (EPIPE);
	}
	if (ptype & MACH_PORT_TYPE_DEAD_NAME) {
		*port = MACH_PORT_DEAD;
		return (0);
	}
	if (ptype & MACH_PORT_TYPE_SEND) {
		kr = mach_port_mod_refs(mach_task_self(), *port,
		    MACH_PORT_RIGHT_SEND, 1);
		if (kr == KERN_INVALID_RIGHT || kr == KERN_INVALID_NAME) {
			*port = MACH_PORT_DEAD;
			return (0);
		}
		return (kr == KERN_SUCCESS) ? 0 : EPIPE;
	}
	if (ptype & MACH_PORT_TYPE_RECEIVE) {
		kr = mach_port_insert_right(mach_task_self(), *port, *port,
		    MACH_MSG_TYPE_MAKE_SEND);
		if (kr == KERN_INVALID_RIGHT || kr == KERN_INVALID_NAME) {
			*port = MACH_PORT_DEAD;
			return (0);
		}
		return (kr == KERN_SUCCESS) ? 0 : EPIPE;
	}
	*port = MACH_PORT_DEAD;
	return (EPIPE);
}

static void
xpc_port_set_release_rights(struct xpc_port_set *ps)
{
	if (ps->buffer == NULL)
		return;
	for (int64_t i = 0; i < ps->port_count; i++) {
		if (MACH_PORT_VALID(ps->buffer[i]))
			(void)mach_port_deallocate(mach_task_self(), ps->buffer[i]);
	}
	ps->port_count = 0;
}

static int64_t
xpc_port_set_append(struct xpc_port_set *ps, mach_port_t port)
{
	if (ps->error != 0)
		return (-1);
	if (ps->port_count >= ps->buffer_size) {
		int64_t new_size = ps->buffer_size * 2;
		mach_port_t *new_buf = realloc(ps->buffer,
		    (size_t)new_size * sizeof(mach_port_t));
		if (new_buf == NULL) {
			ps->error = ENOMEM;
			return (-1);
		}
		ps->buffer = new_buf;
		ps->buffer_size = new_size;
	}

	mach_port_t send_port = port;
	int perr = _xpc_retain_send_right(&send_port);
	if (perr != 0) {
		ps->error = perr;
		return (-1);
	}

	int64_t port_index = ps->port_count++;
	ps->buffer[port_index] = send_port;
	return (port_index);
}

int
xpc_pipe_routine_reply(xpc_object_t xobj)
{
	xpc_assert_nonnull(xobj);

	struct xpc_object *xo;
	size_t size, msg_size;
	struct xpc_message *message = NULL;
	void *packed = NULL;
	nvlist_t *nvlist = NULL;
	kern_return_t kr;
	int err = 0;

	xo = xobj;
	xpc_assert(xo->xo_xpc_type == XPC_TYPE_DICTIONARY, "xpc_object_t not of %s type", "dictionary");

	if (!MACH_PORT_VALID(xo->xo_rport) || xo->xo_seqid == 0)
		return (EINVAL);

	__block struct xpc_port_set port_set;
	port_set.buffer = calloc(16, sizeof(mach_port_t));
	if (port_set.buffer == NULL)
		return (ENOMEM);
	port_set.buffer_size = 16;
	port_set.port_count = 0;
	port_set.error = 0;

	nvlist = xpc2nv(xobj, ^(mach_port_t port) {
		return xpc_port_set_append(&port_set, port);
	});

	if (nvlist == NULL || port_set.error != 0 || nvlist_error(nvlist) != 0) {
		err = port_set.error ? port_set.error : EINVAL;
		xpc_port_set_release_rights(&port_set);
		goto out;
	}
	size = nvlist_size(nvlist);
	msg_size = __DARWIN_ALIGN(sizeof(struct xpc_message));
	if ((message = calloc(msg_size, 1)) == NULL) {
		err = ENOMEM;
		xpc_port_set_release_rights(&port_set);
		goto out;
	}

	packed = nvlist_pack_buffer(nvlist, NULL, &size);
	if (packed == NULL) {
		debugf("Could not pack XPC message for transport");
		err = EINVAL;
		xpc_port_set_release_rights(&port_set);
		goto out;
	}

	mach_port_t rport = xo->xo_rport;
	mach_port_type_t rtype = 0;
	/* xpc_pipe_routine sends a send-once reply right; older clients a send right. */
	(void)mach_port_type(mach_task_self(), rport, &rtype);
	bool is_send_once = (rtype & MACH_PORT_TYPE_SEND_ONCE) != 0;
	message->header.msgh_size = (mach_msg_size_t)msg_size;
	message->header.msgh_bits = MACH_MSGH_BITS(is_send_once ?
	    MACH_MSG_TYPE_MOVE_SEND_ONCE : MACH_MSG_TYPE_COPY_SEND,
	    MACH_MSG_TYPE_MAKE_SEND) | MACH_MSGH_BITS_COMPLEX;
	message->header.msgh_remote_port = rport;
	message->header.msgh_local_port = MACH_PORT_NULL;
	message->id = xo->xo_seqid;

	/* Designated: on LP64 size/count follow the bitfields, not the address. */
	const mach_msg_ool_descriptor_t ool_data = {
		.address = packed,
		.size = (mach_msg_size_t)size,
		.deallocate = FALSE,
		.copy = MACH_MSG_VIRTUAL_COPY,
		.type = MACH_MSG_OOL_DESCRIPTOR,
	};

	const mach_msg_ool_ports_descriptor_t ool_ports = {
		.address = port_set.buffer,
		.count = (mach_msg_size_t)port_set.port_count,
		.deallocate = FALSE,
		.copy = MACH_MSG_VIRTUAL_COPY,
		.disposition = MACH_MSG_TYPE_MOVE_SEND,
		.type = MACH_MSG_OOL_PORTS_DESCRIPTOR,
	};

	message->body.msgh_descriptor_count = 2;
	message->ool_data = ool_data;
	message->ool_ports = ool_ports;

	kr = mach_msg_send(&message->header);
	if (kr != KERN_SUCCESS) {
		int fd = open("/dev/console", O_WRONLY | O_NOCTTY);
		if (fd >= 0) {
			dprintf(fd, "xpc_pipe_routine_reply: kr=0x%x bits=0x%x remote=0x%x\n",
			    kr, message->header.msgh_bits, message->header.msgh_remote_port);
			close(fd);
		}
		xpc_port_set_release_rights(&port_set);
		err = (kr == KERN_INVALID_TASK || kr == MACH_SEND_INVALID_DEST) ? EPIPE : EINVAL;
	} else {
		if (is_send_once)
			xo->xo_rport = MACH_PORT_NULL;
		err = 0;
	}

out:
	free(message);
	free(packed);
	free(port_set.buffer);
	if (nvlist != NULL)
		nvlist_destroy(nvlist);
	return (err);
}

int
xpc_pipe_send(xpc_object_t xobj, mach_port_t dst, mach_port_t local,
    uint64_t id)
{
	return (xpc_pipe_send_local(xobj, dst, local, MACH_MSG_TYPE_MAKE_SEND, id));
}

/* xpc_pipe_send, choosing the right the receiver gets to the local port. */
int
xpc_pipe_send_local(xpc_object_t xobj, mach_port_t dst, mach_port_t local,
    mach_msg_type_name_t local_type, uint64_t id)
{
	struct xpc_object *xo;
	size_t size, msg_size;
	struct xpc_message *message = NULL;
	void *packed = NULL;
	nvlist_t *nvl = NULL;
	kern_return_t kr;
	int err = 0;

	xo = xobj;
	xpc_assert(xo->xo_xpc_type == XPC_TYPE_DICTIONARY, "xpc_object_t not of %s type", "dictionary");

	__block struct xpc_port_set port_set;
	port_set.buffer = calloc(16, sizeof(mach_port_t));
	if (port_set.buffer == NULL)
		return (ENOMEM);
	port_set.buffer_size = 16;
	port_set.port_count = 0;
	port_set.error = 0;

	nvl = xpc2nv(xobj, ^(mach_port_t port) {
		return xpc_port_set_append(&port_set, port);
	});

	if (nvl == NULL || port_set.error != 0 || nvlist_error(nvl) != 0) {
		err = port_set.error ? port_set.error : EINVAL;
		xpc_port_set_release_rights(&port_set);
		goto out;
	}

	size = nvlist_size(nvl);

	msg_size = __DARWIN_ALIGN(sizeof(struct xpc_message));
	if ((message = calloc(msg_size, 1)) == NULL) {
		err = ENOMEM;
		xpc_port_set_release_rights(&port_set);
		goto out;
	}

	packed = nvlist_pack_buffer(nvl, NULL, &size);
	if (packed == NULL) {
		debugf("Could not pack XPC message for transport");
		err = EINVAL;
		xpc_port_set_release_rights(&port_set);
		goto out;
	}

	message->header.msgh_size = (mach_msg_size_t)msg_size;
	message->header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND,
	    local_type) | MACH_MSGH_BITS_COMPLEX;
	message->header.msgh_remote_port = dst;
	message->header.msgh_local_port = local;
	message->id = id;

	/* Designated: on LP64 size/count follow the bitfields, not the address. */
	const mach_msg_ool_descriptor_t ool_data = {
		.address = packed,
		.size = (mach_msg_size_t)size,
		.deallocate = FALSE,
		.copy = MACH_MSG_VIRTUAL_COPY,
		.type = MACH_MSG_OOL_DESCRIPTOR,
	};

	const mach_msg_ool_ports_descriptor_t ool_ports = {
		.address = port_set.buffer,
		.count = (mach_msg_size_t)port_set.port_count,
		.deallocate = FALSE,
		.copy = MACH_MSG_VIRTUAL_COPY,
		.disposition = MACH_MSG_TYPE_MOVE_SEND,
		.type = MACH_MSG_OOL_PORTS_DESCRIPTOR,
	};

	message->body.msgh_descriptor_count = 2;
	message->ool_data = ool_data;
	message->ool_ports = ool_ports;

	kr = mach_msg_send(&message->header);
	if (kr != KERN_SUCCESS) {
		debugf("mach_msg_send() failed, kr=0x%X", kr);
		xpc_port_set_release_rights(&port_set);
		/* The service died or the port was never valid: callers retry on EPIPE. */
		err = (kr == KERN_INVALID_TASK || kr == MACH_SEND_INVALID_DEST) ? EPIPE : EINVAL;
	} else {
		err = 0;
	}

out:
	free(packed);
	free(message);
	free(port_set.buffer);
	if (nvl != NULL)
		nvlist_destroy(nvl);
	return (err);
}

int
xpc_pipe_receive(mach_port_t local, mach_port_t *remote, xpc_object_t *result,
    uint64_t *id)
{
	/* The audit trailer requested below follows the message, so leave room. */
	struct {
		struct xpc_message message;
		mach_msg_audit_trailer_t trailer;
	} buffer;
	struct xpc_message *message = &buffer.message;
	mach_msg_header_t *request = &message->header;
	mach_msg_audit_trailer_t *trailer;
	struct xpc_object *xo = NULL;
	nvlist_t *nv;
	kern_return_t kr;

	*result = NULL;
	memset(&buffer, 0, sizeof(buffer));
	request->msgh_size = sizeof(buffer);
	request->msgh_local_port = local;
	kr = mach_msg(request, MACH_RCV_MSG |
	    MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0) |
	    MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT),
	    0, sizeof(buffer), local, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
	if (kr != KERN_SUCCESS) {
		debugf("mach_msg_receive returned 0x%x", kr);
		return (EINVAL);
	}
	*remote = request->msgh_remote_port;
	*id = message->id;

	/* A send-once reply right was destroyed unused: the peer went away. */
	if (request->msgh_id == MACH_NOTIFY_SEND_ONCE)
		return (EPIPE);
	if ((request->msgh_bits & MACH_MSGH_BITS_COMPLEX) == 0 ||
	    message->body.msgh_descriptor_count != 2) {
		mach_msg_destroy(request);
		return (EINVAL);
	}

	nv = nvlist_unpack(message->ool_data.address, message->ool_data.size);
	if (nv != NULL) {
		xo = nv2xpc(nv, ^(int64_t port_index) {
			xpc_assert(port_index < message->ool_ports.count, "Port index greater than number of ports in buffer");
			mach_port_t *ports = message->ool_ports.address;
			return ports[port_index];
		});
		nvlist_destroy(nv);
	}
	mig_deallocate((vm_address_t)message->ool_data.address, message->ool_data.size);
	mig_deallocate((vm_address_t)message->ool_ports.address, message->ool_ports.count * sizeof(mach_port_t));
	if (xo == NULL)
		return (EINVAL);

	trailer = (mach_msg_audit_trailer_t *)((char *)request + round_msg(request->msgh_size));
	xo->xo_audit_token = malloc(sizeof(trailer->msgh_audit));
	if (xo->xo_audit_token != NULL)
		memcpy(xo->xo_audit_token, &trailer->msgh_audit, sizeof(trailer->msgh_audit));

	xo->xo_rport = request->msgh_remote_port;
	xo->xo_seqid = message->id;
	xo->xo_flags |= _XPC_FROM_WIRE;
	*result = xo;
	return (0);
}

int
xpc_pipe_try_receive(mach_port_t portset, xpc_object_t *requestobj, mach_port_t *rcvport,
	boolean_t (*demux)(mach_msg_header_t *, mach_msg_header_t *), mach_msg_size_t msgsize,
	int flags __unused)
{
	struct xpc_message *message;
	mach_msg_header_t *request;
	kern_return_t kr;
	mach_msg_header_t *response;
	mach_msg_trailer_t *tr;
	int data_size;
	struct xpc_object *xo;
	audit_token_t *auditp;
	mach_msg_size_t receive_size = msgsize;
	mach_msg_size_t response_size = msgsize;

	if (receive_size < sizeof(struct xpc_message)) {
		receive_size = sizeof(struct xpc_message);
	}
	if (response_size < sizeof(struct xpc_message)) {
		response_size = sizeof(struct xpc_message);
	}
	receive_size += sizeof(mach_msg_audit_trailer_t);

	message = calloc(1, receive_size);
	response = calloc(1, response_size);
	if (message == NULL || response == NULL) {
		free(message);
		free(response);
		return ENOMEM;
	}

	request = &message->header;
	request->msgh_size = receive_size;
	request->msgh_local_port = portset;
	kr = mach_msg(request, MACH_RCV_MSG |
	    MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0) |
	    MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT),
	    0, request->msgh_size, request->msgh_local_port,
	    MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);

	if (kr != 0) {
		int fd = open("/dev/console", O_WRONLY | O_NOCTTY);
		if (fd >= 0) {
			dprintf(fd, "xpc_pipe_try_receive: kr=0x%x bits=0x%x size=%u local=0x%x remote=0x%x id=%u\n",
					kr, request->msgh_bits, request->msgh_size,
					request->msgh_local_port, request->msgh_remote_port, request->msgh_id);
			close(fd);
		}
		debugf("mach_msg_receive returned %d\n", kr);
		free(message);
		free(response);
		return kr;
	}
	*rcvport = request->msgh_remote_port;
	if (demux(request, response)) {
		kr = mach_msg_send(response);
		if (kr != 0 && request->msgh_id == 407) {
			int fd = open("/dev/console", O_WRONLY | O_NOCTTY);
			if (fd >= 0) {
				dprintf(fd, "xpc_pipe_try_receive: reply kr=0x%x id=%u reply_id=%u remote=0x%x ret=0x%x\n",
						kr, request->msgh_id, response->msgh_id,
						response->msgh_remote_port, ((mig_reply_error_t *)response)->RetCode);
				close(fd);
			}
		}
		/*  can't do anything with the return code
		* just tell the caller this has been handled
		*/
		free(message);
		free(response);
		return (TRUE);
	}
	debugf("demux returned false\n");
	if ((request->msgh_bits & MACH_MSGH_BITS_COMPLEX) == 0 ||
	    message->body.msgh_descriptor_count != 2) {
		mach_msg_destroy(request);
		free(message);
		free(response);
		return (EINVAL);
	}
	data_size = message->ool_data.size;
	debugf("unpacking data_size=%d", data_size);

	nvlist_t *nvlist = nvlist_unpack(message->ool_data.address, data_size);
	xo = nvlist == NULL ? NULL : nv2xpc(nvlist, ^(int64_t port_index) {
		xpc_assert(port_index < message->ool_ports.count, "Port index greater than number of ports in buffer");
		mach_port_t *ports = message->ool_ports.address;
		return ports[port_index];
	});
	if (nvlist != NULL)
		nvlist_destroy(nvlist);

	mig_deallocate((vm_address_t)message->ool_data.address, message->ool_data.size);
	message->ool_data.address = NULL;
	message->ool_data.size = 0;

	mig_deallocate((vm_address_t)message->ool_ports.address, message->ool_ports.count * sizeof(mach_port_t));
	message->ool_ports.address = NULL;
	message->ool_ports.count = 0;

	if (xo == NULL) {
		free(message);
		free(response);
		return (EINVAL);
	}

	/* is padding for alignment enforced in the kernel?*/
	tr = (mach_msg_trailer_t *)(((char *)message) + request->msgh_size);
	auditp = &((mach_msg_audit_trailer_t *)tr)->msgh_audit;

	xo->xo_audit_token = malloc(sizeof(*auditp));
	memcpy(xo->xo_audit_token, auditp, sizeof(*auditp));

	xo->xo_rport = request->msgh_remote_port;
	xo->xo_seqid = message->id;
	xo->xo_flags |= _XPC_FROM_WIRE;
	*requestobj = xo;
	free(message);
	free(response);
	return (0);
}


static xpc_object_t
xpc_copy_depth(xpc_object_t obj, const void **ancestors, int depth)
{
	struct xpc_object *xo;
	xpc_type_t type;

	if (obj == NULL || depth > 64)
		return (NULL);

	xo = (struct xpc_object *)obj;
	type = xo->xo_xpc_type;

	if (type == XPC_TYPE_DICTIONARY) {
		for (int i = 0; i < depth; i++) {
			if (ancestors[i] == obj)
				return (NULL);
		}
		ancestors[depth] = obj;
		xpc_object_t copy = xpc_dictionary_create(NULL, NULL, 0);
		if (copy == NULL)
			return (NULL);
		__block bool failed = false;
		xpc_dictionary_apply(obj, ^(const char *k, xpc_object_t v) {
			xpc_object_t vc = xpc_copy_depth(v, ancestors, depth + 1);
			if (vc == NULL) {
				failed = true;
				return ((bool)false);
			}
			xpc_dictionary_set_value(copy, k, vc);
			xpc_release(vc);
			return ((bool)true);
		});
		if (failed) {
			xpc_release(copy);
			return (NULL);
		}
		return (copy);
	}
	if (type == XPC_TYPE_ARRAY) {
		for (int i = 0; i < depth; i++) {
			if (ancestors[i] == obj)
				return (NULL);
		}
		ancestors[depth] = obj;
		xpc_object_t copy = xpc_array_create(NULL, 0);
		if (copy == NULL)
			return (NULL);
		__block bool failed = false;
		xpc_array_apply(obj, ^(size_t idx __unused, xpc_object_t v) {
			xpc_object_t vc = xpc_copy_depth(v, ancestors, depth + 1);
			if (vc == NULL) {
				failed = true;
				return ((bool)false);
			}
			xpc_array_append_value(copy, vc);
			xpc_release(vc);
			return ((bool)true);
		});
		if (failed) {
			xpc_release(copy);
			return (NULL);
		}
		return (copy);
	}
	if (type == XPC_TYPE_ERROR)
		return (xpc_retain(obj));
	if (type == XPC_TYPE_NULL)
		return (xpc_null_create());
	if (type == XPC_TYPE_BOOL)
		return (xpc_bool_create(xpc_bool_get_value(obj)));
	if (type == XPC_TYPE_INT64)
		return (xpc_int64_create(xpc_int64_get_value(obj)));
	if (type == XPC_TYPE_UINT64)
		return (xpc_uint64_create(xpc_uint64_get_value(obj)));
	if (type == XPC_TYPE_DOUBLE)
		return (xpc_double_create(xpc_double_get_value(obj)));
	if (type == XPC_TYPE_DATE)
		return (xpc_date_create(xpc_date_get_value(obj)));
	if (type == XPC_TYPE_STRING)
		return (xpc_string_create(xpc_string_get_string_ptr(obj)));
	if (type == XPC_TYPE_DATA)
		return (xpc_data_create(xpc_data_get_bytes_ptr(obj),
		    xpc_data_get_length(obj)));
	if (type == XPC_TYPE_UUID)
		return (xpc_uuid_create(xpc_uuid_get_bytes(obj)));
	if (type == XPC_TYPE_FD) {
		int fd = xpc_fd_dup(obj);
		if (fd < 0)
			return (NULL);
		xpc_object_t res = xpc_fd_create(fd);
		close(fd);
		return (res);
	}
	if (type == XPC_TYPE_ENDPOINT) {
		xpc_u val;
		val.port = xo->xo_port;
		if (_xpc_retain_send_right(&val.port) != 0)
			return (NULL);
		struct xpc_object *ep = _xpc_prim_create(XPC_TYPE_ENDPOINT, val, 0);
		if (ep == NULL && MACH_PORT_VALID(val.port))
			(void)mach_port_deallocate(mach_task_self(), val.port);
		return (ep);
	}
	return (NULL);
}

xpc_object_t
xpc_copy(xpc_object_t obj)
{
	const void *ancestors[65];
	return (xpc_copy_depth(obj, ancestors, 0));
}

int
xpc_call_wakeup(mach_port_t rport, int retcode)
{
	mig_reply_error_t msg;
	int err;
	kern_return_t kr;

	msg.Head.msgh_remote_port = rport;
	msg.RetCode = retcode;
	kr = mach_msg_send(&msg.Head);
	if (kr != KERN_SUCCESS)
		err = (kr == KERN_INVALID_TASK) ? EPIPE : EINVAL;
	else
		err = 0;

	return (err);
}
