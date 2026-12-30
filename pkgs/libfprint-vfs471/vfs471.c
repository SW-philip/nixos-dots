/*
 * Validity VFS471 driver for libfprint, on top of HP's closed vcsFPService.
 *
 * vfs-capture takes one swipe from that daemon and exits: 0 with the picture on
 * stdout, 2 for a swipe it couldn't use, anything else for a fault. One is run each
 * time libfprint waits for a finger. The USB device is only opened, never claimed:
 * the daemon has it.
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 */

#define FP_COMPONENT "vfs471"

#include "drivers_api.h"

#include <signal.h>

#define VFS_CAPTURE "@CAPTURE@"
#define MAX_SIDE 2000

struct _FpDeviceVfs471
{
  FpImageDevice parent;

  GSubprocess  *capture;
  gboolean      deactivating;
};

G_DECLARE_FINAL_TYPE (FpDeviceVfs471, fpi_device_vfs471, FPI, DEVICE_VFS471, FpImageDevice);
G_DEFINE_TYPE (FpDeviceVfs471, fpi_device_vfs471, FP_TYPE_IMAGE_DEVICE);

static FpImage *
image_from_bytes (GBytes *out)
{
  gsize len = 0;
  const guint8 *buf = g_bytes_get_data (out, &len);
  gint32 size[2];
  FpImage *img;

  if (len < sizeof (size))
    return NULL;
  memcpy (size, buf, sizeof (size));
  if (size[0] <= 0 || size[0] > MAX_SIDE || size[1] <= 0 || size[1] > MAX_SIDE ||
      len != sizeof (size) + (gsize) size[0] * size[1])
    return NULL;

  img = fp_image_new (size[0], size[1]);
  memcpy (img->data, buf + sizeof (size), len - sizeof (size));
  img->flags = FPI_IMAGE_COLORS_INVERTED | FPI_IMAGE_V_FLIPPED;
  return img;
}

static void
capture_done (GObject *source, GAsyncResult *res, gpointer user_data)
{
  g_autoptr(FpDeviceVfs471) self = user_data;
  g_autoptr(GSubprocess) proc = G_SUBPROCESS (source);
  g_autoptr(GBytes) out = NULL;
  g_autoptr(GError) error = NULL;
  FpImageDevice *dev = FP_IMAGE_DEVICE (self);
  FpImage *img = NULL;
  gint status;

  g_subprocess_communicate_finish (proc, res, &out, NULL, &error);
  self->capture = NULL;

  if (self->deactivating)
    {
      self->deactivating = FALSE;
      fpi_image_device_deactivate_complete (dev, NULL);
      return;
    }

  status = !error && g_subprocess_get_if_exited (proc) ? g_subprocess_get_exit_status (proc) : 1;
  if (status == 0)
    img = image_from_bytes (out);

  if (img)
    {
      fp_dbg ("swipe: %ux%u", img->width, img->height);
      fpi_image_device_report_finger_status (dev, TRUE);
      fpi_image_device_image_captured (dev, img);
      fpi_image_device_report_finger_status (dev, FALSE);
    }
  else if (status == 0 || status == 2)
    {
      /* a retry is only taken from the capture state */
      fpi_image_device_report_finger_status (dev, TRUE);
      fpi_image_device_retry_scan (dev, FP_DEVICE_RETRY_GENERAL);
      fpi_image_device_report_finger_status (dev, FALSE);
    }
  else
    {
      fpi_image_device_session_error (dev,
                                      fpi_device_error_new_msg (FP_DEVICE_ERROR_GENERAL,
                                                                "vfs-capture failed, is vfs471.service running?"));
    }
}

static void
dev_change_state (FpImageDevice *dev, FpiImageDeviceState state)
{
  FpDeviceVfs471 *self = FPI_DEVICE_VFS471 (dev);
  GError *error = NULL;

  if (state != FPI_IMAGE_DEVICE_STATE_AWAIT_FINGER_ON)
    return;

  g_assert (!self->capture);
  self->capture = g_subprocess_new (G_SUBPROCESS_FLAGS_STDOUT_PIPE, &error, VFS_CAPTURE, NULL);
  if (!self->capture)
    {
      fpi_image_device_session_error (dev, error);
      return;
    }
  /* capture_done owns the process and this reference */
  g_subprocess_communicate_async (self->capture, NULL, NULL, capture_done, g_object_ref (self));
}

static void
dev_deactivate (FpImageDevice *dev)
{
  FpDeviceVfs471 *self = FPI_DEVICE_VFS471 (dev);

  if (!self->capture)
    {
      fpi_image_device_deactivate_complete (dev, NULL);
      return;
    }
  self->deactivating = TRUE;
  g_subprocess_send_signal (self->capture, SIGTERM);
}

static void
dev_activate (FpImageDevice *dev)
{
  fpi_image_device_activate_complete (dev, NULL);
}

static void
dev_open (FpImageDevice *dev)
{
  fpi_image_device_open_complete (dev, NULL);
}

static void
dev_close (FpImageDevice *dev)
{
  fpi_image_device_close_complete (dev, NULL);
}

static const FpIdEntry id_table[] = {
  { .vid = 0x138a, .pid = 0x003c, },
  { .vid = 0, .pid = 0, .driver_data = 0 },
};

static void
fpi_device_vfs471_init (FpDeviceVfs471 *self)
{
}

static void
fpi_device_vfs471_class_init (FpDeviceVfs471Class *klass)
{
  FpDeviceClass *dev_class = FP_DEVICE_CLASS (klass);
  FpImageDeviceClass *img_class = FP_IMAGE_DEVICE_CLASS (klass);

  dev_class->id = "vfs471";
  dev_class->full_name = "Validity VFS471";
  dev_class->type = FP_DEVICE_TYPE_USB;
  dev_class->id_table = id_table;
  dev_class->scan_type = FP_SCAN_TYPE_SWIPE;

  img_class->img_open = dev_open;
  img_class->img_close = dev_close;
  img_class->activate = dev_activate;
  img_class->change_state = dev_change_state;
  img_class->deactivate = dev_deactivate;
}
