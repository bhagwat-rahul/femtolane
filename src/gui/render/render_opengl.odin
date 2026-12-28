#+build linux
#+private
package render

@(require) import gl "vendor:OpenGL"
@(require) import "vendor:egl"

when !USE_GLES {
	GL_PROFILE :: "OpenGL 3.3 Core"
	GL_API :: egl.OPENGL_API
	GL_RENDERABLE_BIT :: egl.OPENGL_BIT
	GL_CONTEXT_ATTRS :: [?]i32{egl.CONTEXT_MAJOR_VERSION, 3, egl.CONTEXT_MINOR_VERSION, 3,
	                          egl.CONTEXT_OPENGL_PROFILE_MASK, egl.CONTEXT_OPENGL_CORE_PROFILE_BIT, egl.NONE}
	GLSL_HEADER :: `#version 330 core`

	load_gl :: proc() {
		gl.load_up_to(3, 3, egl.gl_set_proc_address)
	}
}
