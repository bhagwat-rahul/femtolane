#+build linux
#+private
package render

@(require) import gl "vendor:OpenGL"
@(require) import "vendor:egl"

when USE_GLES {
	GL_PROFILE :: "OpenGL ES 3.0"
	GL_API :: egl.OPENGL_ES_API
	GL_RENDERABLE_BIT :: egl.OPENGL_ES3_BIT
	GL_CONTEXT_ATTRS :: [?]i32{egl.CONTEXT_CLIENT_VERSION, 3, egl.NONE}
	GLSL_HEADER :: `#version 300 es
precision highp float;
precision highp int;`

	load_gl :: proc() {
		gl.load_gles_up_to(3, 0, egl.gl_set_proc_address)
	}
}
